import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

void main() {
  group('WorkflowExecutor', () {
    late ValidatedPlan plan;
    late OperationCatalog catalog;
    late _FakeStateStore store;
    late _FakePlacement placement;
    late _FakeRunner runner;
    late WorkflowExecutor executor;

    test('requires a complete shape for each Judge decision', () {
      expect(
        () => FinalizationProposal(decision: JudgeDecision.pass),
        throwsArgumentError,
      );
      expect(
        () => FinalizationProposal(decision: JudgeDecision.abstain),
        throwsArgumentError,
      );
      expect(
        () => FinalizationProposal(decision: JudgeDecision.revise),
        throwsArgumentError,
      );
    });

    setUp(() {
      plan = validatedPlan();
      catalog = catalogFor(plan.turn);
      store = _FakeStateStore();
      placement = _FakePlacement(catalog);
      runner = _FakeRunner(catalog);
      executor = WorkflowExecutor(
        stateStore: store,
        catalogProvider: (plan) => catalogFor(plan.turn),
        placement: placement,
        inputResolver: _FakeInputResolver(catalog),
        taskRunner: runner,
        identityGenerator: _FakeIdentityGenerator(),
      );
    });

    WorkflowExecutor executorWithFinalizer(
      List<FinalizationProposal> proposals,
    ) => WorkflowExecutor(
      stateStore: store,
      catalogProvider: (plan) => catalogFor(plan.turn),
      placement: placement,
      inputResolver: _FakeInputResolver(catalog),
      taskRunner: runner,
      identityGenerator: _FakeIdentityGenerator(),
      finalizer: _FakeFinalizer(proposals),
    );

    test(
      'executes independent work concurrently then releases its consumer',
      () async {
        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'si-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
        expect(
          runner.completedTaskIds,
          containsAll(['weather', 'soil', 'disease']),
        );
        expect(runner.maxConcurrent, greaterThanOrEqualTo(2));
        expect(
          report.snapshot.acceptedResults.keys,
          containsAll(['weather', 'soil', 'disease']),
        );
        expect(runner.locales, everyElement('si-LK'));
        expect(
          store.claimedTaskIds,
          containsAll(['weather', 'soil', 'disease']),
        );
      },
    );

    test(
      'opens a corrected revision and carries forward verified unaffected work',
      () async {
        final previous = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );
        final diseaseReads =
            previous.snapshot.acceptedResults['disease']!.reads;
        final currentVersions = {
          for (final read in diseaseReads) read.key: read,
        };
        final nextPlan = validatedPlan(revision: 2);

        final revised = await executor.revise(
          request: StartTurnRequest(
            plan: nextPlan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
          previousSnapshot: previous.snapshot,
          previousTurn: plan.turn,
          changedInputSlots: const {'date'},
          currentInputVersions: currentVersions,
          now: DateTime.utc(2026, 12, 16),
        );

        expect(revised.status, WorkflowAdvanceStatus.readyToFinalize);
        expect(runner.attempts['disease'], 1);
        expect(runner.attempts['weather'], 2);
        expect(runner.attempts['soil'], 2);
        expect(
          revised.snapshot.tasks
              .firstWhere((task) => task.taskId == 'disease')
              .activeResultRevision,
          1,
        );
      },
    );

    test(
      'commits a Judge PASS outcome through the WorkflowStateStore',
      () async {
        executor = executorWithFinalizer([
          FinalizationProposal(
            decision: JudgeDecision.pass,
            finalText: 'Advice verified by the Judge.',
          ),
        ]);

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.completed);
        expect(report.outcome!.finalText, 'Advice verified by the Judge.');
        expect(report.snapshot.outcome!.status, TurnOutcomeStatus.completed);
      },
    );

    test('persists Judge ABSTAIN instead of returning empty advice', () async {
      executor = executorWithFinalizer([
        FinalizationProposal(
          decision: JudgeDecision.abstain,
          safeReason: 'Available evidence is insufficient for advice.',
        ),
      ]);

      final report = await executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: DateTime.now().add(const Duration(seconds: 5)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
        ),
      );

      expect(report.status, WorkflowAdvanceStatus.abstained);
      expect(report.outcome!.finalText, isNull);
      expect(report.snapshot.outcome!.safeReason, contains('insufficient'));
    });

    test(
      'rejects Judge revision requests for tasks outside the validated plan',
      () async {
        executor = executorWithFinalizer([
          FinalizationProposal(
            decision: JudgeDecision.revise,
            taskIdsToRevise: const {'unknown-task'},
          ),
        ]);

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.abstained);
        expect(report.outcome!.safeReason, contains('invalid task revision'));
        expect(report.snapshot.revision, 1);
      },
    );

    test(
      'uses Judge REVISE to rerun the selected task and downstream dependents',
      () async {
        executor = executorWithFinalizer([
          FinalizationProposal(
            decision: JudgeDecision.revise,
            taskIdsToRevise: const {'weather'},
          ),
          FinalizationProposal(
            decision: JudgeDecision.pass,
            finalText: 'Revised advice.',
          ),
        ]);

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.completed);
        expect(report.snapshot.revision, 2);
        expect(runner.attempts['weather'], 2);
        expect(runner.attempts['soil'], 2);
        expect(runner.attempts['disease'], 1);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'disease')
              .activeResultRevision,
          1,
        );
      },
    );

    test('abstains when the Judge revision limit is reached', () async {
      executor = executorWithFinalizer([
        for (var i = 0; i < 3; i++)
          FinalizationProposal(
            decision: JudgeDecision.revise,
            taskIdsToRevise: const {'weather'},
          ),
      ]);

      final report = await executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: DateTime.now().add(const Duration(seconds: 5)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
        ),
      );

      expect(report.status, WorkflowAdvanceStatus.abstained);
      expect(report.outcome!.safeReason, contains('did not pass'));
      expect(report.snapshot.revision, 3);
    });

    test(
      'defers an unavailable task while independent work completes',
      () async {
        placement.waitTaskIds.add('weather');

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.deferredTaskIds, contains('weather'));
        expect(report.snapshot.acceptedResults.keys, contains('disease'));
        expect(report.snapshot.acceptedResults.keys, isNot(contains('soil')));
        expect(report.status, WorkflowAdvanceStatus.progressed);
      },
    );

    test(
      'rejects a worker reply whose correlation belongs to another attempt',
      () async {
        runner.mutateResult = (request, result) => TaskOutcome(
          correlation: TaskCorrelation(
            turnId: result.correlation.turnId,
            revision: result.correlation.revision + 1,
            taskId: result.correlation.taskId,
            invocationId: result.correlation.invocationId,
            requestId: result.correlation.requestId,
            attempt: result.correlation.attempt,
            operationId: result.correlation.operationId,
            implementationId: result.correlation.implementationId,
            site: result.correlation.site,
            inputDigest: result.correlation.inputDigest,
            contractVersion: result.correlation.contractVersion,
            policyVersion: result.correlation.policyVersion,
          ),
          status: result.status,
          payload: result.payload,
          reads: result.reads,
          outputDigest: result.outputDigest,
          producedAt: result.producedAt,
          implementationVersion: result.implementationVersion,
        );

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
        expect(report.snapshot.acceptedResults, isEmpty);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'weather')
              .state,
          TaskState.failed,
        );
        expect(placement.placementByTask['soil'], isNull);
      },
    );

    test(
      'rejects a result with wrong output type or consumed input version',
      () async {
        runner.mutateResult = (request, result) => TaskOutcome(
          correlation: result.correlation,
          status: result.status,
          payload: TypedValue(type: const ValueType('WrongType'), value: 'bad'),
          reads: [
            ConsumedInputVersion(key: 'stale', version: 9, digest: 'wrong'),
          ],
          outputDigest: 'sha256:bad',
          producedAt: result.producedAt,
          implementationVersion: result.implementationVersion,
        );

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.snapshot.acceptedResults, isEmpty);
        expect(
          report.snapshot.tasks.where((task) => task.state == TaskState.failed),
          hasLength(2),
        );
      },
    );

    test(
      'keeps a Mobile turn local even if placement recommends cloud',
      () async {
        placement.forceCloudTaskIds.add('weather');

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(placement.placementByTask, contains('weather'));
        expect(runner.attempts['weather'], isNull);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'weather')
              .state,
          TaskState.failed,
        );
      },
    );

    test(
      'settles tasks as timed out when the deadline expires before dispatch',
      () async {
        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().subtract(const Duration(seconds: 1)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
        expect(runner.attempts, isEmpty);
        expect(
          report.snapshot.tasks
              .where((task) => task.state == TaskState.timedOut)
              .map((task) => task.taskId),
          containsAll(['weather', 'disease']),
        );
        // Updated: a dependent of a settled failure is now recorded as
        // `blocked` (it was left `pending`, which the real Blackboard treats
        // as unsettled and rejects at completeTurn).
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'soil')
              .state,
          TaskState.blocked,
        );
      },
    );

    test(
      'does not dispatch a task whose placement finishes after the deadline',
      () async {
        placement.delay = const Duration(milliseconds: 150);

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(milliseconds: 60)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(runner.attempts, isEmpty);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'weather')
              .state,
          TaskState.timedOut,
        );
      },
    );

    test(
      'does not dispatch a task whose inputs resolve after the deadline',
      () async {
        final slowExecutor = WorkflowExecutor(
          stateStore: store,
          catalogProvider: (plan) => catalogFor(plan.turn),
          placement: placement,
          inputResolver: _FakeInputResolver(
            catalog,
            delay: const Duration(milliseconds: 150),
          ),
          taskRunner: runner,
          identityGenerator: _FakeIdentityGenerator(),
        );

        final report = await slowExecutor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(milliseconds: 60)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(runner.attempts, isEmpty);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'weather')
              .state,
          TaskState.timedOut,
        );
      },
    );

    test(
      'times out unresponsive workers without accepting a late reply',
      () async {
        runner.neverComplete = true;

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(milliseconds: 20)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
        expect(report.snapshot.acceptedResults, isEmpty);
        expect(
          report.snapshot.tasks
              .where((task) => task.state == TaskState.timedOut)
              .map((task) => task.taskId),
          containsAll(['weather', 'disease']),
        );
      },
    );

    test('retries a retryable failure inside one advance after retryDelay and bounds attempts', () async {
      // Previously encoded buggy behaviour: the failed task stayed in the
      // advance's dispatched set, so a second manual advance was required.
      const delay = Duration(milliseconds: 40);
      executor = WorkflowExecutor(
        stateStore: store,
        catalogProvider: (plan) => catalogFor(plan.turn),
        placement: placement,
        inputResolver: _FakeInputResolver(catalog),
        taskRunner: runner,
        identityGenerator: _FakeIdentityGenerator(),
        retryDelay: delay,
      );
      runner.failureForTask = (taskId, attempt) => taskId == 'weather'
          ? TaskFailure(code: TaskFailureCode.unavailable, retryable: true)
          : null;

      final report = await executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: DateTime.now().add(const Duration(seconds: 5)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
        ),
      );

      expect(runner.attempts['weather'], 2, reason: 'maxTaskAttempts is 2');
      final gap = runner.startTimes['weather']!;
      expect(
        gap.last.difference(gap.first),
        greaterThanOrEqualTo(delay),
        reason: 'the second attempt must wait for the configured delay',
      );
      expect(
        report.snapshot.tasks
            .firstWhere((task) => task.taskId == 'weather')
            .state,
        TaskState.failed,
      );
      expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
      expect(
        report.assessment.settledGaps.map((gap) => gap.taskId),
        contains('soil'),
      );
    });

    test(
      'does not retry before retryAt and honours a longer retryAfter',
      () async {
        executor = WorkflowExecutor(
          stateStore: store,
          catalogProvider: (plan) => catalogFor(plan.turn),
          placement: placement,
          inputResolver: _FakeInputResolver(catalog),
          taskRunner: runner,
          identityGenerator: _FakeIdentityGenerator(),
          retryDelay: Duration.zero,
        );
        runner.failureForTask = (taskId, attempt) =>
            taskId == 'weather' && attempt == 1
            ? TaskFailure(
                code: TaskFailureCode.rateLimited,
                retryable: true,
                retryAfter: const Duration(milliseconds: 60),
              )
            : null;

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        final times = runner.startTimes['weather']!;
        expect(times, hasLength(2));
        expect(
          times.last.difference(times.first),
          greaterThanOrEqualTo(const Duration(milliseconds: 60)),
        );
        expect(report.snapshot.acceptedResults.keys, contains('soil'));
      },
    );

    test(
      'does not wait for a retry that would land after the deadline',
      () async {
        executor = WorkflowExecutor(
          stateStore: store,
          catalogProvider: (plan) => catalogFor(plan.turn),
          placement: placement,
          inputResolver: _FakeInputResolver(catalog),
          taskRunner: runner,
          identityGenerator: _FakeIdentityGenerator(),
          retryDelay: const Duration(seconds: 30),
        );
        runner.failureForTask = (taskId, attempt) => taskId == 'weather'
            ? TaskFailure(code: TaskFailureCode.network, retryable: true)
            : null;

        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 2)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );

        expect(runner.attempts['weather'], 1);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'weather')
              .state,
          TaskState.failed,
        );
      },
    );

    test('starts a dependent as soon as its prerequisite commits, before an unrelated slow sibling finishes', () async {
      final slowGate = Completer<void>();
      runner.gates['disease'] = slowGate.future;
      final report = executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: DateTime.now().add(const Duration(seconds: 5)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
        ),
      );
      // soil depends on weather only; disease is held open.
      await runner.waitForStart('soil');
      expect(
        runner.completedTaskIds,
        isNot(contains('disease')),
        reason: 'the dependent must not wait for the unrelated slow task',
      );
      slowGate.complete();
      final done = await report;
      expect(done.status, WorkflowAdvanceStatus.readyToFinalize);
      expect(
        done.snapshot.acceptedResults.keys,
        containsAll(['weather', 'soil', 'disease']),
      );
    });

    test('propagates programming errors from the placement port', () async {
      placement.errorForTask['weather'] = StateError('broken placement');
      await expectLater(
        executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        ),
        throwsStateError,
      );
    });

    test(
      'does not start a worker when placement outlasts the turn deadline',
      () async {
        placement.delay = const Duration(milliseconds: 400);
        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(milliseconds: 250)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );
        expect(runner.attempts, isEmpty);
        expect(report.dispatchedTaskIds, isEmpty);
      },
    );

    test('treats a runtime Exception from placement as transient', () async {
      placement.errorForTask['weather'] = const FormatException('transient');
      final report = await executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: DateTime.now().add(const Duration(seconds: 5)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
        ),
      );
      expect(report.deferredTaskIds, contains('weather'));
      expect(
        report.snapshot.tasks
            .firstWhere((task) => task.taskId == 'weather')
            .state,
        TaskState.waiting,
      );
    });

    test(
      'propagates an Error thrown by the worker after settling the attempt',
      () async {
        runner.throwForTask['disease'] = StateError('worker bug');
        await expectLater(
          executor.start(
            StartTurnRequest(
              plan: plan,
              deadline: DateTime.now().add(const Duration(seconds: 5)),
              locale: 'en-LK',
              initialSnapshotSequence: 0,
            ),
          ),
          throwsStateError,
        );
        final snapshot = await store.readSnapshot(plan.turn.turnId, 1);
        final disease = snapshot.tasks.firstWhere(
          (task) => task.taskId == 'disease',
        );
        expect(disease.state, TaskState.failed);
        expect(disease.activeAttempt, isNull);
      },
    );

    test(
      'treats a runtime Exception from the worker as a retryable failure',
      () async {
        runner.throwForTask['disease'] = const FormatException('network');
        executor = WorkflowExecutor(
          stateStore: store,
          catalogProvider: (plan) => catalogFor(plan.turn),
          placement: placement,
          inputResolver: _FakeInputResolver(catalog),
          taskRunner: runner,
          identityGenerator: _FakeIdentityGenerator(),
          retryDelay: Duration.zero,
        );
        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );
        expect(runner.attempts['disease'], 2);
        expect(
          report.snapshot.tasks
              .firstWhere((task) => task.taskId == 'disease')
              .state,
          TaskState.failed,
        );
      },
    );

    test(
      'settles a task whose commit the store rejects instead of throwing',
      () async {
        store.rejectCommitFor.add('weather');
        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );
        final weather = report.snapshot.tasks.firstWhere(
          (task) => task.taskId == 'weather',
        );
        expect(weather.state, TaskState.failed);
        expect(weather.activeAttempt, isNull);
        expect(report.status, WorkflowAdvanceStatus.readyToFinalize);
        expect(report.assessment.inFlightTaskIds, isEmpty);
      },
    );

    test('throws when the store leaves a failed attempt in flight', () async {
      store.ignoreFailureRecords = true;
      runner.failureForTask = (taskId, attempt) => taskId == 'disease'
          ? TaskFailure(code: TaskFailureCode.invalidInput, retryable: false)
          : null;
      await expectLater(
        executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('in flight'),
          ),
        ),
      );
    });

    test(
      'keeps an in-flight task from making the turn look terminal',
      () async {
        final gate = Completer<void>();
        runner.gates['disease'] = gate.future;
        executor = executorWithFinalizer([
          FinalizationProposal(decision: JudgeDecision.pass, finalText: 'ok'),
        ]);
        var finalized = false;
        final advancing = executor
            .start(
              StartTurnRequest(
                plan: plan,
                deadline: DateTime.now().add(const Duration(seconds: 5)),
                locale: 'en-LK',
                initialSnapshotSequence: 0,
              ),
            )
            .then((report) {
              finalized = true;
              return report;
            });
        await runner.waitForStart('soil');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(finalized, isFalse, reason: 'disease is still running');
        gate.complete();
        expect((await advancing).status, WorkflowAdvanceStatus.completed);
      },
    );

    test(
      'reports the plan of the revision it describes after a Judge REVISE',
      () async {
        executor = executorWithFinalizer([
          FinalizationProposal(
            decision: JudgeDecision.revise,
            taskIdsToRevise: const {'weather'},
          ),
          FinalizationProposal(decision: JudgeDecision.pass, finalText: 'ok'),
        ]);
        final report = await executor.start(
          StartTurnRequest(
            plan: plan,
            deadline: DateTime.now().add(const Duration(seconds: 5)),
            locale: 'en-LK',
            initialSnapshotSequence: 0,
          ),
        );
        expect(report.plan.turn.revision, 2);
        expect(report.snapshot.revision, report.plan.turn.revision);
      },
    );

    test('cancels a running mobile-owned turn and returns a cancelled outcome state', () async {
      runner.waitForCancellation = true;
      final advancing = executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: DateTime.now().add(const Duration(seconds: 5)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));

      await executor.cancel(
        CancelTurnRequest(
          turnId: plan.turn.turnId,
          revision: plan.turn.revision,
        ),
      );
      final report = await advancing;

      expect(report.status, WorkflowAdvanceStatus.cancelled);
      expect(
        report.snapshot.tasks.every(
          (task) => task.state == TaskState.cancelled,
        ),
        isTrue,
      );
    });
  });
}

class _FakeStateStore implements WorkflowStateStore {
  ValidatedPlan? _plan;
  final Map<String, TaskRecordSnapshot> _records = {};
  final Map<String, TaskOutcome> _results = {};
  final Map<String, ConsumedInputVersion> _currentInputVersions = {};
  TurnOutcome? _outcome;
  int _sequence = 0;
  final claimedTaskIds = <String>[];
  final rejectCommitFor = <String>{};
  bool ignoreFailureRecords = false;

  @override
  Future<WorkflowSnapshot> start(StartTurnRequest request) async {
    _plan = request.plan;
    _records
      ..clear()
      ..addEntries(
        request.plan.tasks.map(
          (task) => MapEntry(
            task.id,
            TaskRecordSnapshot(
              taskId: task.id,
              state: TaskState.pending,
              dependencies: task.dependencies,
              consumedInputs: const [],
            ),
          ),
        ),
      );
    _results.clear();
    _currentInputVersions.clear();
    _outcome = null;
    _sequence = request.initialSnapshotSequence;
    return _snapshot();
  }

  @override
  Future<WorkflowSnapshot> startRevision(StartRevisionRequest request) async {
    if (_plan!.turn.turnId != request.expectedTurnId ||
        _plan!.turn.revision != request.expectedPreviousRevision) {
      throw StateError('Previous revision changed.');
    }
    _plan = request.nextTurn.plan;
    _outcome = null;
    _results
      ..clear()
      ..addAll(request.reusableResults);
    _records
      ..clear()
      ..addEntries(
        _plan!.tasks.map((task) {
          final result = request.reusableResults[task.id];
          return MapEntry(
            task.id,
            TaskRecordSnapshot(
              taskId: task.id,
              state: result == null
                  ? TaskState.pending
                  : result.status == TaskResultStatus.partial
                  ? TaskState.partial
                  : TaskState.succeeded,
              dependencies: task.dependencies,
              consumedInputs: result?.reads ?? const [],
              activeResultRevision: result?.correlation.revision,
            ),
          );
        }),
      );
    _sequence = request.nextTurn.initialSnapshotSequence;
    return _snapshot();
  }

  @override
  Future<WorkflowSnapshot> readSnapshot(String turnId, int revision) async =>
      _snapshot();

  @override
  Future<ClaimTaskAttemptResponse> claimTaskAttempt(
    ClaimTaskAttemptRequest request,
  ) async {
    if (request.expectedRevision != _plan!.turn.revision ||
        request.expectedSnapshotSequence != _sequence) {
      return ClaimTaskAttemptResponse(
        status: ClaimTaskAttemptStatus.stale,
        snapshotSequence: _sequence,
      );
    }
    final task = _records[request.correlation.taskId]!;
    if (task.activeAttempt != null) {
      return ClaimTaskAttemptResponse(
        status: ClaimTaskAttemptStatus.alreadyClaimed,
        snapshotSequence: _sequence,
      );
    }
    for (final dependency in task.dependencies) {
      if (!_results.containsKey(dependency)) {
        return ClaimTaskAttemptResponse(
          status: ClaimTaskAttemptStatus.notReady,
          snapshotSequence: _sequence,
        );
      }
    }
    _records[task.taskId] = TaskRecordSnapshot(
      taskId: task.taskId,
      state: TaskState.dispatching,
      dependencies: task.dependencies,
      consumedInputs: request.inputs,
      attemptCount: task.attemptCount + 1,
      activeAttempt: request.correlation,
    );
    claimedTaskIds.add(task.taskId);
    _sequence++;
    return ClaimTaskAttemptResponse(
      status: ClaimTaskAttemptStatus.claimed,
      snapshotSequence: _sequence,
    );
  }

  @override
  Future<WorkflowSnapshot> deferTask(DeferTaskRequest request) async {
    final task = _records[request.taskId]!;
    _records[task.taskId] = TaskRecordSnapshot(
      taskId: task.taskId,
      state: request.state,
      dependencies: task.dependencies,
      consumedInputs: task.consumedInputs,
      attemptCount: task.attemptCount,
      blockedReason: request.reason,
    );
    _sequence++;
    return _snapshot();
  }

  @override
  Future<WorkflowSnapshot> recordTaskFailure(
    RecordTaskFailureRequest request,
  ) async {
    final task = _records[request.correlation.taskId]!;
    if (ignoreFailureRecords) return _snapshot();
    final retry = request.retryAt != null;
    _records[task.taskId] = TaskRecordSnapshot(
      taskId: task.taskId,
      state: request.failure.code == TaskFailureCode.timeout
          ? TaskState.timedOut
          : request.failure.code == TaskFailureCode.cancelled
          ? TaskState.cancelled
          : retry
          ? TaskState.waiting
          : TaskState.failed,
      dependencies: task.dependencies,
      consumedInputs: task.consumedInputs,
      attemptCount: task.attemptCount,
      blockedReason: request.failure.safeDetail ?? request.failure.code.name,
      retryAt: request.retryAt,
    );
    _sequence++;
    return _snapshot();
  }

  @override
  Future<CommitTaskResultResponse> commitTaskResult(
    CommitTaskResultRequest request,
  ) async {
    if (request.expectedRevision != _plan!.turn.revision ||
        request.expectedSnapshotSequence != _sequence) {
      return CommitTaskResultResponse(
        status: CommitTaskResultStatus.stale,
        snapshotSequence: _sequence,
      );
    }
    final task = _records[request.result.correlation.taskId]!;
    if (rejectCommitFor.contains(task.taskId) ||
        task.activeAttempt?.invocationId !=
            request.result.correlation.invocationId) {
      return CommitTaskResultResponse(
        status: CommitTaskResultStatus.rejected,
        snapshotSequence: _sequence,
      );
    }
    _results[task.taskId] = request.result;
    for (final read in request.result.reads) {
      _currentInputVersions[read.key] = read;
    }
    _records[task.taskId] = TaskRecordSnapshot(
      taskId: task.taskId,
      state: request.result.status == TaskResultStatus.partial
          ? TaskState.partial
          : TaskState.succeeded,
      dependencies: task.dependencies,
      consumedInputs: request.result.reads,
      attemptCount: task.attemptCount,
      activeResultRevision: request.result.correlation.revision,
    );
    _sequence++;
    return CommitTaskResultResponse(
      status: CommitTaskResultStatus.accepted,
      snapshotSequence: _sequence,
    );
  }

  @override
  Future<CompleteTurnResponse> completeTurn(CompleteTurnRequest request) async {
    if (request.expectedRevision != _plan!.turn.revision ||
        request.expectedSnapshotSequence != _sequence ||
        request.outcome.revision != _plan!.turn.revision) {
      return CompleteTurnResponse(
        status: CompleteTurnStatus.stale,
        snapshotSequence: _sequence,
      );
    }
    _outcome = request.outcome;
    _sequence++;
    return CompleteTurnResponse(
      status: CompleteTurnStatus.completed,
      snapshotSequence: _sequence,
    );
  }

  @override
  Future<WorkflowSnapshot> cancelTurn(CancelTurnRequest request) async {
    for (final entry in _records.entries.toList()) {
      final task = entry.value;
      if (task.state == TaskState.succeeded ||
          task.state == TaskState.partial) {
        continue;
      }
      _records[entry.key] = TaskRecordSnapshot(
        taskId: task.taskId,
        state: TaskState.cancelled,
        dependencies: task.dependencies,
        consumedInputs: task.consumedInputs,
        attemptCount: task.attemptCount,
      );
    }
    _sequence++;
    _outcome = TurnOutcome(
      turnId: _plan!.turn.turnId,
      revision: _plan!.turn.revision,
      status: TurnOutcomeStatus.cancelled,
      safeReason: 'Cancelled.',
    );
    return _snapshot();
  }

  WorkflowSnapshot _snapshot() => WorkflowSnapshot(
    turnId: _plan!.turn.turnId,
    revision: _plan!.turn.revision,
    sequence: _sequence,
    tasks: _records.values.toList(),
    acceptedResults: Map.of(_results),
    currentInputVersions: Map.of(_currentInputVersions),
    outcome: _outcome,
  );
}

class _FakeFinalizer implements WorkflowFinalizer {
  _FakeFinalizer(this.proposals);

  final List<FinalizationProposal> proposals;
  int _index = 0;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async => proposals[_index++];
}

class _FakePlacement implements TaskPlacementCoordinator {
  _FakePlacement(this.catalog);

  final OperationCatalog catalog;
  final waitTaskIds = <String>{};
  final forceCloudTaskIds = <String>{};
  final placementByTask = <String, String>{};
  final errorForTask = <String, Object>{};
  Duration? delay;
  final Map<String, ImplementationDescriptor> _implementations = {};

  @override
  Future<TaskPlacementDecision> place(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final error = errorForTask[task.id];
    if (error != null) throw error;
    if (delay != null) await Future<void>.delayed(delay!);
    if (forceCloudTaskIds.contains(task.id)) {
      final id = 'impl-cloud-${task.id}';
      _implementations[id] = ImplementationDescriptor(
        implementationId: id,
        operationId: task.operationId,
        site: ExecutionSite.cloud,
        contractVersion: catalog.operation(task.operationId)!.contractVersion,
        implementationVersion: '1.0',
      );
      placementByTask[task.id] = id;
      return TaskPlacementDecision(
        status: PlacementStatus.selected,
        implementationId: id,
        site: ExecutionSite.cloud,
      );
    }
    if (waitTaskIds.contains(task.id)) {
      return TaskPlacementDecision(
        status: PlacementStatus.wait,
        reason: 'Waiting for local resources.',
        retryWhenConditionsChange: true,
      );
    }
    final id = 'impl-${task.id}';
    placementByTask[task.id] = id;
    _implementations[id] = ImplementationDescriptor(
      implementationId: id,
      operationId: task.operationId,
      site: ExecutionSite.local,
      contractVersion: catalog.operation(task.operationId)!.contractVersion,
      implementationVersion: '1.0',
    );
    return TaskPlacementDecision(
      status: PlacementStatus.selected,
      implementationId: id,
      site: ExecutionSite.local,
    );
  }

  @override
  Future<ImplementationDescriptor?> implementation(
    String implementationId,
  ) async => _implementations[implementationId];
}

class _FakeInputResolver implements TaskInputResolver {
  _FakeInputResolver(this.catalog, {this.delay});

  final OperationCatalog catalog;
  final Duration? delay;

  @override
  Future<ResolvedTaskInputs> resolve({
    required ValidatedTask task,
    required WorkflowSnapshot snapshot,
    required ImplementationDescriptor implementation,
  }) async {
    if (delay != null) await Future<void>.delayed(delay!);
    final operation = catalog.operation(task.operationId)!;
    final reads = [
      for (final entry in task.inputs.entries)
        if (entry.value.sourceKind != InputSourceKind.absentOptional)
          ConsumedInputVersion(
            key: '${task.id}:${entry.key}',
            version: 1,
            digest: 'read-${task.id}-${entry.key}',
          ),
    ];
    return ResolvedTaskInputs(
      values: {
        for (final port in operation.inputs)
          port.name: TypedValue(
            type: port.type,
            value: 'value:${task.id}:${port.name}',
          ),
      },
      reads: reads,
      digest: 'input-${task.id}',
    );
  }
}

class _FakeRunner implements TaskRunner {
  _FakeRunner(this.catalog);

  final OperationCatalog catalog;
  final completedTaskIds = <String>[];
  final locales = <String>[];
  final attempts = <String, int>{};
  TaskOutcome Function(TaskInvocation, TaskOutcome)? mutateResult;
  TaskFailure? Function(String, int)? failureForTask;
  bool waitForCancellation = false;
  bool neverComplete = false;
  final gates = <String, Future<void>>{};
  final throwForTask = <String, Object>{};
  final startTimes = <String, List<DateTime>>{};
  final _started = <String, Completer<void>>{};
  int _active = 0;
  int maxConcurrent = 0;

  Future<void> waitForStart(String taskId) =>
      (_started[taskId] ??= Completer<void>()).future;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final taskId = request.correlation.taskId;
    _active++;
    if (_active > maxConcurrent) maxConcurrent = _active;
    attempts[taskId] = (attempts[taskId] ?? 0) + 1;
    startTimes.putIfAbsent(taskId, () => []).add(DateTime.now());
    final started = _started[taskId] ??= Completer<void>();
    if (!started.isCompleted) started.complete();
    locales.add(request.locale);
    final thrown = throwForTask[taskId];
    if (thrown != null) {
      _active--;
      throw thrown;
    }
    final gate = gates[taskId];
    if (gate != null) await gate;
    if (neverComplete) {
      return Completer<TaskOutcome>().future;
    }
    if (waitForCancellation) {
      await request.cancellation;
      _active--;
      return TaskOutcome(
        correlation: request.correlation,
        status: TaskResultStatus.cancelled,
        failure: const TaskFailure(
          code: TaskFailureCode.cancelled,
          retryable: false,
        ),
        reads: request.reads,
        producedAt: DateTime.now(),
        implementationVersion: '1.0',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final failure = failureForTask?.call(taskId, request.correlation.attempt);
    if (failure != null) {
      _active--;
      return TaskOutcome(
        correlation: request.correlation,
        status: TaskResultStatus.failed,
        failure: failure,
        reads: request.reads,
        producedAt: DateTime.now(),
        implementationVersion: '1.0',
      );
    }
    final operation = catalog.operation(request.correlation.operationId)!;
    var result = TaskOutcome(
      correlation: request.correlation,
      status: TaskResultStatus.succeeded,
      payload: TypedValue(type: operation.outputType, value: 'result:$taskId'),
      reads: request.reads,
      outputDigest: 'sha256:result:$taskId',
      producedAt: DateTime.now(),
      implementationVersion: '1.0',
    );
    result = mutateResult?.call(request, result) ?? result;
    completedTaskIds.add(taskId);
    _active--;
    return result;
  }
}

class _FakeIdentityGenerator implements RequestIdentityGenerator {
  int _next = 0;

  @override
  String createId() => 'id-${_next++}';
}
