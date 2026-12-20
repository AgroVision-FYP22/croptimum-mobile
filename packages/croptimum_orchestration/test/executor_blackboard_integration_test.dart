import 'dart:async';

import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

/// Runs the real [WorkflowExecutor] against the real
/// [InMemoryWorkflowStateStore] so the two halves of the state contract are
/// exercised together (the unit tests use a fake store).
void main() {
  late DateTime deadline;
  late _Runner runner;
  late InMemoryWorkflowStateStore store;

  setUp(() {
    deadline = DateTime.now().add(const Duration(seconds: 20));
    runner = _Runner();
    store = InMemoryWorkflowStateStore();
  });

  WorkflowExecutor buildExecutor({
    WorkflowStateStore? stateStore,
    TaskPlacementCoordinator? placement,
    WorkflowFinalizer? finalizer,
    Duration retryDelay = const Duration(milliseconds: 40),
  }) => WorkflowExecutor(
    stateStore: stateStore ?? store,
    catalogProvider: (plan) => catalogFor(plan.turn),
    placement: placement ?? _Placement(),
    inputResolver: _Resolver(),
    taskRunner: runner,
    identityGenerator: _Ids(),
    finalizer: finalizer,
    retryDelay: retryDelay,
  );

  StartTurnRequest startRequest(ValidatedPlan plan, {int dateVersion = 1}) =>
      StartTurnRequest(
        plan: plan,
        deadline: deadline,
        locale: 'en-LK',
        initialSnapshotSequence: 0,
        initialInputVersions: _inputs(dateVersion),
      );

  test(
    'cancel(revision 1) stops a Judge REVISE re-run on revision 2',
    () async {
      final gate = Completer<void>();
      var workerSawCancellation = false;
      runner.behaviour = (request) async {
        if (request.correlation.revision == 2 &&
            request.correlation.taskId == 'weather') {
          unawaited(
            request.cancellation.then((_) => workerSawCancellation = true),
          );
          await gate.future;
        }
        return null;
      };
      var judged = 0;
      final executor = buildExecutor(
        finalizer: _Finalizer((_) async {
          judged++;
          return judged == 1
              ? FinalizationProposal(
                  decision: JudgeDecision.revise,
                  taskIdsToRevise: const {'weather'},
                )
              : FinalizationProposal(
                  decision: JudgeDecision.pass,
                  finalText: 'ok',
                );
        }),
      );
      final plan = validatedPlan();
      final advancing = executor.start(startRequest(plan));

      await runner.waitForStart('weather', revision: 2);
      // The caller only knows revision 1; the turn is already on revision 2.
      await executor.cancel(
        CancelTurnRequest(turnId: plan.turn.turnId, revision: 1),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(workerSawCancellation, isTrue);

      final report = await advancing;
      gate.complete();
      expect(report.status, WorkflowAdvanceStatus.cancelled);
      expect(report.plan.turn.revision, 2);
      final head = await store.readSnapshot(plan.turn.turnId, 2);
      expect(head.outcome?.status, TurnOutcomeStatus.cancelled);
      expect(runner.runs, isNot(contains('soil@2')));
    },
  );

  test(
    'cancelling any earlier revision cancels the head revision in the store',
    () async {
      final executor = buildExecutor();
      final plan = validatedPlan();
      await executor.start(startRequest(plan));
      final next = validatedPlan(revision: 2);
      final first = await store.readSnapshot(plan.turn.turnId, 1);
      await store.startRevision(
        StartRevisionRequest(
          nextTurn: startRequest(next),
          expectedTurnId: plan.turn.turnId,
          expectedPreviousRevision: 1,
          currentInputVersions: first.currentInputVersions,
          affectedTaskIds: const {'weather', 'soil'},
          reusableResults: {'disease': first.acceptedResults['disease']!},
          invalidatedResultReasons: const {},
        ),
      );
      final cancelled = await store.cancelTurn(
        CancelTurnRequest(turnId: plan.turn.turnId, revision: 1),
      );
      expect(cancelled.revision, 2);
      expect(cancelled.outcome?.status, TurnOutcomeStatus.cancelled);
    },
  );

  test('honours the retry delay inside one advance and settles after maxTaskAttempts', () async {
    runner.behaviour = (request) async {
      if (request.correlation.taskId == 'weather' &&
          request.correlation.attempt == 1) {
        return _failure(request, TaskFailureCode.network, retryable: true);
      }
      return null;
    };
    final executor = buildExecutor(
      retryDelay: const Duration(milliseconds: 80),
    );
    final report = await executor.start(startRequest(validatedPlan()));

    final times = runner.startTimes['weather']!;
    expect(times, hasLength(2));
    expect(
      times.last.difference(times.first),
      greaterThanOrEqualTo(const Duration(milliseconds: 80)),
    );
    expect(
      report.snapshot.acceptedResults.keys,
      containsAll(['weather', 'soil']),
    );
    expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
  });

  test(
    'stops retrying at maxTaskAttempts and reports the dependent as a gap',
    () async {
      runner.behaviour = (request) async =>
          request.correlation.taskId == 'weather'
          ? _failure(request, TaskFailureCode.network, retryable: true)
          : null;
      final executor = buildExecutor(
        retryDelay: const Duration(milliseconds: 10),
      );
      final report = await executor.start(startRequest(validatedPlan()));

      expect(runner.startTimes['weather'], hasLength(2));
      expect(
        report.snapshot.tasks.firstWhere((t) => t.taskId == 'weather').state,
        TaskState.failed,
      );
      expect(
        report.assessment.settledGaps.map((g) => g.taskId),
        contains('soil'),
      );
    },
  );

  test(
    'a rejected commit settles the task instead of failing completeTurn',
    () async {
      final rejecting = _RejectingStore(store, rejectFor: {'weather'});
      final executor = buildExecutor(
        stateStore: rejecting,
        finalizer: _Finalizer(
          (_) async => FinalizationProposal(
            decision: JudgeDecision.pass,
            finalText: 'ok',
          ),
        ),
      );
      final report = await executor.start(startRequest(validatedPlan()));

      expect(rejecting.rejections, 1);
      final weather = report.snapshot.tasks.firstWhere(
        (t) => t.taskId == 'weather',
      );
      expect(weather.state, TaskState.failed);
      expect(weather.activeAttempt, isNull);
      expect(report.status, WorkflowAdvanceStatus.completed);
    },
  );

  test(
    'releases a dependent before an unrelated slow sibling finishes',
    () async {
      final slow = Completer<void>();
      runner.behaviour = (request) async {
        if (request.correlation.taskId == 'disease') await slow.future;
        return null;
      };
      final executor = buildExecutor();
      final advancing = executor.start(startRequest(validatedPlan()));

      await runner.waitForStart('soil');
      expect(runner.completed, isNot(contains('disease')));
      final midFlight = await store.readSnapshot('turn-1', 1);
      expect(midFlight.acceptedResults.keys, contains('weather'));
      expect(midFlight.acceptedResults.keys, isNot(contains('disease')));
      slow.complete();
      final report = await advancing;
      expect(report.snapshot.acceptedResults.keys, hasLength(3));
    },
  );

  test(
    'reuses an independent result across two successive corrections',
    () async {
      final executor = buildExecutor();
      var report = await executor.start(startRequest(validatedPlan()));
      for (var revision = 2; revision <= 3; revision++) {
        final previousPlan = report.plan;
        report = await executor.revise(
          request: startRequest(
            validatedPlan(revision: revision),
            dateVersion: revision,
          ),
          previousSnapshot: report.snapshot,
          previousTurn: previousPlan.turn,
          changedInputSlots: const {'date'},
          currentInputVersions: {
            ...report.snapshot.currentInputVersions,
            'date': _inputs(revision)['date']!,
          },
        );
        expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
      }
      // 'disease' never reads the date: it runs once, in revision 1.
      expect(runner.runs.where((run) => run.startsWith('disease@')), [
        'disease@1',
      ]);
      expect(runner.runs.where((run) => run.startsWith('weather@')), [
        'weather@1',
        'weather@2',
        'weather@3',
      ]);
      expect(
        report.snapshot.tasks
            .firstWhere((task) => task.taskId == 'disease')
            .activeResultRevision,
        1,
      );
    },
  );

  test('propagates a programming Error from the placement port and leaves nothing in flight', () async {
    final executor = buildExecutor(
      placement: _Placement(errorFor: {'disease': StateError('bad port')}),
    );
    await expectLater(
      executor.start(startRequest(validatedPlan())),
      throwsStateError,
    );
    final snapshot = await store.readSnapshot('turn-1', 1);
    expect(
      snapshot.tasks.where(
        (task) =>
            task.state == TaskState.dispatching ||
            task.state == TaskState.running,
      ),
      isEmpty,
    );
  });

  test('a runtime Exception from placement leaves the task waiting', () async {
    final executor = buildExecutor(
      placement: _Placement(errorFor: {'disease': const FormatException('x')}),
    );
    final report = await executor.start(startRequest(validatedPlan()));
    expect(report.deferredTaskIds, ['disease']);
    expect(
      report.snapshot.tasks.firstWhere((t) => t.taskId == 'disease').state,
      TaskState.waiting,
    );
    expect(report.status, WorkflowAdvanceStatus.progressed);
  });
}

Map<String, ConsumedInputVersion> _inputs(int dateVersion) => {
  'date': ConsumedInputVersion(
    key: 'date',
    version: dateVersion,
    digest: 'date-v$dateVersion',
  ),
  'crop': ConsumedInputVersion(key: 'crop', version: 1, digest: 'crop-v1'),
  'topic': ConsumedInputVersion(key: 'topic', version: 1, digest: 'topic-v1'),
};

TaskOutcome _failure(
  TaskInvocation request,
  TaskFailureCode code, {
  required bool retryable,
}) => TaskOutcome(
  correlation: request.correlation,
  status: TaskResultStatus.failed,
  reads: request.reads,
  failure: TaskFailure(code: code, retryable: retryable),
  producedAt: DateTime.now(),
  implementationVersion: '1.0',
);

class _Placement implements TaskPlacementCoordinator {
  _Placement({this.errorFor = const {}});

  final Map<String, Object> errorFor;

  @override
  Future<TaskPlacementDecision> place(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final error = errorFor[task.id];
    if (error != null) throw error;
    return TaskPlacementDecision(
      status: PlacementStatus.selected,
      implementationId: 'impl-${task.id}',
      site: ExecutionSite.local,
    );
  }

  @override
  Future<ImplementationDescriptor?> implementation(String id) async {
    final taskId = id.substring('impl-'.length);
    final operation = validatedPlan().tasks
        .firstWhere((task) => task.id == taskId)
        .operationId;
    return ImplementationDescriptor(
      implementationId: id,
      operationId: operation,
      site: ExecutionSite.local,
      contractVersion: 1,
      implementationVersion: '1.0',
    );
  }
}

class _Resolver implements TaskInputResolver {
  @override
  Future<ResolvedTaskInputs> resolve({
    required ValidatedTask task,
    required WorkflowSnapshot snapshot,
    required ImplementationDescriptor implementation,
  }) async {
    final catalog = catalogFor(
      ResolvedTurn(
        turnId: snapshot.turnId,
        revision: snapshot.revision,
        mode: ExecutionMode.mobile,
        coordinator: TurnCoordinator.mobile,
        allowedSites: const {ExecutionSite.local},
        permissions: const ExecutionPermissions(),
        policyVersion: 'policy-1',
      ),
    );
    final operation = catalog.operation(task.operationId)!;
    final ports = {for (final port in operation.inputs) port.name: port};
    final values = <String, TypedValue>{};
    final reads = <ConsumedInputVersion>[];
    for (final entry in task.inputs.entries) {
      final binding = entry.value;
      final key = binding.sourceKind == InputSourceKind.taskOutput
          ? taskOutputVersionKey(binding.sourceId!)
          : binding.sourceId!;
      final version = snapshot.currentInputVersions[key]!;
      values[entry.key] = TypedValue(
        type: ports[entry.key]!.type,
        value: version.digest,
      );
      reads.add(version);
    }
    return ResolvedTaskInputs(
      values: values,
      reads: reads,
      digest: reads.map((read) => '${read.key}@${read.version}').join('|'),
    );
  }
}

class _Runner implements TaskRunner {
  Future<TaskOutcome?> Function(TaskInvocation request)? behaviour;
  final runs = <String>[];
  final completed = <String>[];
  final startTimes = <String, List<DateTime>>{};
  final _started = <String, Completer<void>>{};

  Future<void> waitForStart(String taskId, {int revision = 1}) =>
      (_started['$taskId@$revision'] ??= Completer<void>()).future;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final id = request.correlation.taskId;
    final revision = request.correlation.revision;
    runs.add('$id@$revision');
    startTimes.putIfAbsent(id, () => []).add(DateTime.now());
    final started = _started['$id@$revision'] ??= Completer<void>();
    if (!started.isCompleted) started.complete();
    final custom = await behaviour?.call(request);
    if (custom != null) return custom;
    final operation = catalogFor(
      ResolvedTurn(
        turnId: request.correlation.turnId,
        revision: revision,
        mode: ExecutionMode.mobile,
        coordinator: TurnCoordinator.mobile,
        allowedSites: const {ExecutionSite.local},
        permissions: const ExecutionPermissions(),
        policyVersion: 'policy-1',
      ),
    ).operation(request.correlation.operationId)!;
    completed.add(id);
    return TaskOutcome(
      correlation: request.correlation,
      status: TaskResultStatus.succeeded,
      payload: TypedValue(type: operation.outputType, value: 'result:$id'),
      reads: request.reads,
      outputDigest: 'out:$id:${request.correlation.inputDigest}',
      producedAt: DateTime.now(),
      implementationVersion: '1.0',
    );
  }
}

class _Ids implements RequestIdentityGenerator {
  int _next = 0;

  @override
  String createId() => 'id-${++_next}';
}

class _Finalizer implements WorkflowFinalizer {
  _Finalizer(this._decide);

  final Future<FinalizationProposal> Function(WorkflowSnapshot) _decide;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) => _decide(snapshot);
}

/// Real store with a commit that is rejected once per listed task, to model a
/// Blackboard refusing a result the Executor considered valid.
class _RejectingStore implements WorkflowStateStore {
  _RejectingStore(this._inner, {required this.rejectFor});

  final WorkflowStateStore _inner;
  final Set<String> rejectFor;
  int rejections = 0;

  @override
  Future<CommitTaskResultResponse> commitTaskResult(
    CommitTaskResultRequest request,
  ) async {
    if (rejectFor.remove(request.result.correlation.taskId)) {
      rejections++;
      return CommitTaskResultResponse(
        status: CommitTaskResultStatus.rejected,
        snapshotSequence: 0,
        reason: 'Result attempt or consumed inputs are no longer valid.',
      );
    }
    return _inner.commitTaskResult(request);
  }

  @override
  Future<WorkflowSnapshot> start(StartTurnRequest request) =>
      _inner.start(request);

  @override
  Future<WorkflowSnapshot> startRevision(StartRevisionRequest request) =>
      _inner.startRevision(request);

  @override
  Future<WorkflowSnapshot> readSnapshot(String turnId, int revision) =>
      _inner.readSnapshot(turnId, revision);

  @override
  Future<ClaimTaskAttemptResponse> claimTaskAttempt(
    ClaimTaskAttemptRequest request,
  ) => _inner.claimTaskAttempt(request);

  @override
  Future<WorkflowSnapshot> deferTask(DeferTaskRequest request) =>
      _inner.deferTask(request);

  @override
  Future<WorkflowSnapshot> recordTaskFailure(
    RecordTaskFailureRequest request,
  ) => _inner.recordTaskFailure(request);

  @override
  Future<CompleteTurnResponse> completeTurn(CompleteTurnRequest request) =>
      _inner.completeTurn(request);

  @override
  Future<WorkflowSnapshot> cancelTurn(CancelTurnRequest request) =>
      _inner.cancelTurn(request);
}
