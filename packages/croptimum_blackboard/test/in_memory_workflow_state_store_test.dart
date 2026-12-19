import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  late InMemoryWorkflowStateStore store;
  late ValidatedPlan plan;
  late Map<String, ConsumedInputVersion> versions;

  setUp(() {
    store = InMemoryWorkflowStateStore();
    plan = _plan(1);
    versions = _turnVersions();
  });

  test('starts immutable revision snapshot with turn input versions', () async {
    final snapshot = await store.start(_startRequest(plan, versions));

    expect(snapshot.turnId, 'turn-1');
    expect(snapshot.revision, 1);
    expect(snapshot.sequence, 0);
    expect(
      snapshot.tasks.map((task) => task.state),
      everyElement(TaskState.pending),
    );
    expect(snapshot.currentInputVersions.keys, versions.keys);
    for (final key in versions.keys) {
      expect(
        _versionTuple(snapshot.currentInputVersions[key]!),
        _versionTuple(versions[key]!),
      );
    }
    expect(() => snapshot.currentInputVersions.clear(), throwsUnsupportedError);
    await expectLater(
      store.start(_startRequest(plan, versions)),
      throwsStateError,
    );
  });

  test(
    'does not claim dependent work before prerequisite output is accepted',
    () async {
      final snapshot = await store.start(_startRequest(plan, versions));
      final claim = await store.claimTaskAttempt(
        _claim(
          plan,
          'soil',
          sequence: snapshot.sequence,
          reads: [versions['crop']!, _outputVersion('weather')],
        ),
      );

      expect(claim.status, ClaimTaskAttemptStatus.notReady);
      expect((await store.readSnapshot('turn-1', 1)).sequence, 0);
    },
  );

  test(
    'claims only current declared reads and commits output atomically',
    () async {
      final started = await store.start(_startRequest(plan, versions));
      final weatherReads = [versions['date']!];
      final claimed = await store.claimTaskAttempt(
        _claim(
          plan,
          'weather',
          sequence: started.sequence,
          reads: weatherReads,
        ),
      );
      expect(claimed.status, ClaimTaskAttemptStatus.claimed);
      expect(claimed.snapshotSequence, 1);

      final duplicateClaim = await store.claimTaskAttempt(
        _claim(plan, 'weather', sequence: 1, reads: weatherReads),
      );
      expect(duplicateClaim.status, ClaimTaskAttemptStatus.alreadyClaimed);

      final result = _result(plan, 'weather', reads: weatherReads);
      final committed = await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: result,
        ),
      );
      expect(committed.status, CommitTaskResultStatus.accepted);
      expect(committed.snapshotSequence, 2);

      final snapshot = await store.readSnapshot('turn-1', 1);
      expect(
        snapshot.tasks.firstWhere((task) => task.taskId == 'weather').state,
        TaskState.succeeded,
      );
      expect(
        _versionTuple(
          snapshot.currentInputVersions[taskOutputVersionKey('weather')]!,
        ),
        _versionTuple(_outputVersion('weather')),
      );
      final replay = await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: result,
        ),
      );
      expect(replay.status, CommitTaskResultStatus.duplicate);
    },
  );

  test('rejects stale input reads and stale attempt responses', () async {
    final started = await store.start(_startRequest(plan, versions));
    final badReads = [
      ConsumedInputVersion(key: 'date', version: 1, digest: 'old-date'),
    ];
    final rejectedClaim = await store.claimTaskAttempt(
      _claim(plan, 'weather', sequence: started.sequence, reads: badReads),
    );
    expect(rejectedClaim.status, ClaimTaskAttemptStatus.notReady);

    final weatherReads = [versions['date']!];
    await store.claimTaskAttempt(
      _claim(plan, 'weather', sequence: started.sequence, reads: weatherReads),
    );
    final stale = await store.commitTaskResult(
      CommitTaskResultRequest(
        expectedRevision: 1,
        expectedSnapshotSequence: 0,
        result: _result(plan, 'weather', reads: weatherReads),
      ),
    );
    expect(stale.status, CommitTaskResultStatus.stale);
    expect((await store.readSnapshot('turn-1', 1)).acceptedResults, isEmpty);
  });

  test(
    'records retryable failure and allows a distinct next attempt',
    () async {
      final started = await store.start(_startRequest(plan, versions));
      final reads = [versions['date']!];
      final first = _correlation(plan, 'weather', attempt: 1);
      await store.claimTaskAttempt(
        ClaimTaskAttemptRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: started.sequence,
          correlation: first,
          inputs: reads,
        ),
      );
      final failed = await store.recordTaskFailure(
        RecordTaskFailureRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          correlation: first,
          failure: const TaskFailure(
            code: TaskFailureCode.network,
            retryable: true,
          ),
          retryAt: DateTime.utc(2026, 12, 17),
        ),
      );
      expect(failed.tasks.first.state, TaskState.waiting);
      expect(failed.sequence, 2);
      final second = await store.claimTaskAttempt(
        _claim(plan, 'weather', attempt: 2, sequence: 2, reads: reads),
      );
      expect(second.status, ClaimTaskAttemptStatus.claimed);
    },
  );

  test(
    'rejects unknown operations and results from a different attempt',
    () async {
      await store.start(_startRequest(plan, versions));
      final reads = [versions['date']!];
      final valid = _correlation(plan, 'weather');
      final invalid = TaskCorrelation(
        turnId: valid.turnId,
        revision: valid.revision,
        taskId: valid.taskId,
        invocationId: valid.invocationId,
        requestId: valid.requestId,
        attempt: valid.attempt,
        operationId: const OperationId('unknown.operation'),
        implementationId: valid.implementationId,
        site: valid.site,
        inputDigest: valid.inputDigest,
        contractVersion: valid.contractVersion,
        policyVersion: valid.policyVersion,
      );
      final rejectedClaim = await store.claimTaskAttempt(
        ClaimTaskAttemptRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 0,
          correlation: invalid,
          inputs: reads,
        ),
      );
      expect(rejectedClaim.status, ClaimTaskAttemptStatus.notReady);

      await store.claimTaskAttempt(
        _claim(plan, 'weather', sequence: 0, reads: reads),
      );
      final validResult = _result(plan, 'weather', reads: reads);
      final wrongAttempt = TaskOutcome(
        correlation: _correlation(plan, 'weather', attempt: 2),
        status: validResult.status,
        payload: validResult.payload,
        reads: reads,
        outputDigest: validResult.outputDigest,
        producedAt: validResult.producedAt,
        implementationVersion: validResult.implementationVersion,
      );
      final rejectedResult = await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: wrongAttempt,
        ),
      );
      expect(rejectedResult.status, CommitTaskResultStatus.rejected);
      expect((await store.readSnapshot('turn-1', 1)).acceptedResults, isEmpty);
    },
  );

  test(
    'reuses only compatible result with still-current consumed versions',
    () async {
      final started = await store.start(_startRequest(plan, versions));
      final diseaseReads = [versions['crop']!, versions['topic']!];
      await store.claimTaskAttempt(
        _claim(
          plan,
          'disease',
          sequence: started.sequence,
          reads: diseaseReads,
        ),
      );
      final disease = _result(plan, 'disease', reads: diseaseReads);
      await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: disease,
        ),
      );

      final nextPlan = _plan(2);
      final current = {
        ...versions,
        taskOutputVersionKey('disease'): _outputVersion('disease'),
      };
      final next = await store.startRevision(
        StartRevisionRequest(
          nextTurn: _startRequest(nextPlan, versions),
          expectedTurnId: 'turn-1',
          expectedPreviousRevision: 1,
          currentInputVersions: current,
          affectedTaskIds: const {'weather', 'soil'},
          reusableResults: {'disease': disease},
          invalidatedResultReasons: const {
            'weather': 'date corrected',
            'soil': 'forecast changed',
          },
        ),
      );
      expect(next.revision, 2);
      expect(next.acceptedResults['disease'], same(disease));
      expect(
        next.tasks.firstWhere((task) => task.taskId == 'disease').state,
        TaskState.succeeded,
      );
      expect(
        next.tasks.firstWhere((task) => task.taskId == 'weather').state,
        TaskState.pending,
      );
      expect(
        _versionTuple(
          next.currentInputVersions[taskOutputVersionKey('disease')]!,
        ),
        _versionTuple(current[taskOutputVersionKey('disease')]!),
      );
    },
  );

  test(
    'rejects reuse if an input consumed by that result has changed',
    () async {
      await store.start(_startRequest(plan, versions));
      final reads = [versions['crop']!, versions['topic']!];
      await store.claimTaskAttempt(
        _claim(plan, 'disease', sequence: 0, reads: reads),
      );
      final result = _result(plan, 'disease', reads: reads);
      await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: result,
        ),
      );
      final changedCrop = ConsumedInputVersion(
        key: 'crop',
        version: 2,
        digest: 'crop-v2',
      );
      await expectLater(
        store.startRevision(
          StartRevisionRequest(
            nextTurn: _startRequest(_plan(2), {
              ...versions,
              'crop': changedCrop,
            }),
            expectedTurnId: 'turn-1',
            expectedPreviousRevision: 1,
            currentInputVersions: {...versions, 'crop': changedCrop},
            affectedTaskIds: const {'weather', 'soil'},
            reusableResults: {'disease': result},
            invalidatedResultReasons: const {'weather': 'changed'},
          ),
        ),
        throwsStateError,
      );
    },
  );

  test('completes only settled work and makes completion idempotent', () async {
    final snapshot = await store.start(_startRequest(plan, versions));
    final outcome = TurnOutcome(
      turnId: 'turn-1',
      revision: 1,
      status: TurnOutcomeStatus.completed,
      finalText: 'Done',
    );
    final incomplete = await store.completeTurn(
      CompleteTurnRequest(
        expectedRevision: 1,
        expectedSnapshotSequence: snapshot.sequence,
        outcome: outcome,
      ),
    );
    expect(incomplete.status, CompleteTurnStatus.rejected);
    final cancelled = await store.cancelTurn(
      const CancelTurnRequest(turnId: 'turn-1', revision: 1),
    );
    expect(cancelled.outcome?.status, TurnOutcomeStatus.cancelled);
    expect(
      cancelled.tasks.every((task) => task.state == TaskState.cancelled),
      isTrue,
    );
  });

  test(
    'completes after all tasks settle and accepts an identical replay',
    () async {
      await store.start(_startRequest(plan, versions));
      var sequence = 0;
      for (final taskId in ['weather', 'soil', 'disease']) {
        final reads = switch (taskId) {
          'weather' => [versions['date']!],
          'soil' => [versions['crop']!, _outputVersion('weather')],
          _ => [versions['crop']!, versions['topic']!],
        };
        final claim = await store.claimTaskAttempt(
          _claim(plan, taskId, sequence: sequence, reads: reads),
        );
        expect(claim.status, ClaimTaskAttemptStatus.claimed);
        final committed = await store.commitTaskResult(
          CommitTaskResultRequest(
            expectedRevision: 1,
            expectedSnapshotSequence: claim.snapshotSequence,
            result: _result(plan, taskId, reads: reads),
          ),
        );
        expect(committed.status, CommitTaskResultStatus.accepted);
        sequence = committed.snapshotSequence;
      }

      final outcome = TurnOutcome(
        turnId: 'turn-1',
        revision: 1,
        status: TurnOutcomeStatus.completed,
        finalText: 'Advice',
      );
      final completed = await store.completeTurn(
        CompleteTurnRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: sequence,
          outcome: outcome,
        ),
      );
      expect(completed.status, CompleteTurnStatus.completed);
      final replay = await store.completeTurn(
        CompleteTurnRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: sequence,
          outcome: outcome,
        ),
      );
      expect(replay.status, CompleteTurnStatus.completed);
      expect(replay.snapshotSequence, completed.snapshotSequence);
    },
  );

  group('retry timing', () {
    test('persists retryAt and refuses to claim before it passes', () async {
      var now = DateTime.utc(2026, 12, 16, 10);
      store = InMemoryWorkflowStateStore(clock: () => now);
      final started = await store.start(_startRequest(plan, versions));
      final reads = [versions['date']!];
      final claim = await store.claimTaskAttempt(
        _claim(plan, 'weather', sequence: started.sequence, reads: reads),
      );
      final retryAt = now.add(const Duration(seconds: 5));
      final failed = await store.recordTaskFailure(
        RecordTaskFailureRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: claim.snapshotSequence,
          correlation: _correlation(plan, 'weather'),
          failure: const TaskFailure(
            code: TaskFailureCode.network,
            retryable: true,
          ),
          retryAt: retryAt,
        ),
      );
      final record = failed.tasks.firstWhere((t) => t.taskId == 'weather');
      expect(record.state, TaskState.waiting);
      expect(record.retryAt, retryAt);

      now = retryAt.subtract(const Duration(milliseconds: 1));
      final early = await store.claimTaskAttempt(
        _claim(
          plan,
          'weather',
          attempt: 2,
          sequence: failed.sequence,
          reads: reads,
        ),
      );
      expect(early.status, ClaimTaskAttemptStatus.notReady);

      now = retryAt;
      final onTime = await store.claimTaskAttempt(
        _claim(
          plan,
          'weather',
          attempt: 2,
          sequence: failed.sequence,
          reads: reads,
        ),
      );
      expect(onTime.status, ClaimTaskAttemptStatus.claimed);
      final claimed = await store.readSnapshot('turn-1', 1);
      expect(
        claimed.tasks.firstWhere((t) => t.taskId == 'weather').retryAt,
        isNull,
        reason: 'retryAt is cleared once the task is claimed again',
      );
    });
  });

  group('turn-scoped state', () {
    test('cancelling an earlier revision cancels the head revision', () async {
      final first = await store.start(_startRequest(plan, versions));
      final nextPlan = _plan(2);
      await store.startRevision(
        StartRevisionRequest(
          nextTurn: _startRequest(nextPlan, versions),
          expectedTurnId: 'turn-1',
          expectedPreviousRevision: 1,
          currentInputVersions: first.currentInputVersions,
          affectedTaskIds: {for (final task in nextPlan.tasks) task.id},
          reusableResults: const {},
          invalidatedResultReasons: const {},
        ),
      );

      final cancelled = await store.cancelTurn(
        const CancelTurnRequest(turnId: 'turn-1', revision: 1),
      );

      expect(cancelled.revision, 2);
      expect(cancelled.outcome?.status, TurnOutcomeStatus.cancelled);
      expect(cancelled.outcome?.revision, 2);
      expect(
        cancelled.tasks.every((task) => task.state == TaskState.cancelled),
        isTrue,
      );
      final old = await store.readSnapshot('turn-1', 1);
      expect(
        old.outcome,
        isNull,
        reason: 'the superseded revision is untouched',
      );
      await expectLater(
        store.cancelTurn(
          const CancelTurnRequest(turnId: 'turn-1', revision: 9),
        ),
        throwsStateError,
      );
    });

    test('request and invocation ids are scoped to their own turn', () async {
      await store.start(_startRequest(plan, versions));
      final otherPlan = _plan(1, turnId: 'turn-2');
      await store.start(_startRequest(otherPlan, versions));
      final reads = [versions['date']!];

      final a = await store.claimTaskAttempt(
        _claim(plan, 'weather', sequence: 0, reads: reads),
      );
      // Same request/invocation ids in a different turn are not duplicates.
      final b = await store.claimTaskAttempt(
        _claim(otherPlan, 'weather', sequence: 0, reads: reads),
      );
      expect(a.status, ClaimTaskAttemptStatus.claimed);
      expect(b.status, ClaimTaskAttemptStatus.claimed);

      // Within one turn a reused request id is still refused.
      await store.recordTaskFailure(
        RecordTaskFailureRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: a.snapshotSequence,
          correlation: _correlation(plan, 'weather'),
          failure: const TaskFailure(
            code: TaskFailureCode.network,
            retryable: true,
          ),
          retryAt: DateTime.utc(2000),
        ),
      );
      final replay = await store.claimTaskAttempt(
        ClaimTaskAttemptRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 2,
          correlation: TaskCorrelation(
            turnId: 'turn-1',
            revision: 1,
            taskId: 'weather',
            invocationId: 'weather-invocation-2',
            requestId: 'weather-request-1',
            attempt: 2,
            operationId: const OperationId('weather.forecast'),
            implementationId: 'local-worker',
            site: ExecutionSite.local,
            inputDigest: 'inputs-weather-2',
            contractVersion: 1,
            policyVersion: 'policy-1',
          ),
          inputs: reads,
        ),
      );
      expect(replay.status, ClaimTaskAttemptStatus.notReady);
    });
  });
}

StartTurnRequest _startRequest(
  ValidatedPlan plan,
  Map<String, ConsumedInputVersion> versions,
) => StartTurnRequest(
  plan: plan,
  deadline: DateTime.utc(2026, 12, 20),
  locale: 'si-LK',
  initialSnapshotSequence: 0,
  initialInputVersions: versions,
);

Map<String, ConsumedInputVersion> _turnVersions() => {
  'date': ConsumedInputVersion(key: 'date', version: 1, digest: 'date-v1'),
  'crop': ConsumedInputVersion(key: 'crop', version: 1, digest: 'crop-v1'),
  'topic': ConsumedInputVersion(key: 'topic', version: 1, digest: 'topic-v1'),
};

List<Object> _versionTuple(ConsumedInputVersion version) => [
  version.key,
  version.version,
  version.digest,
];

ConsumedInputVersion _outputVersion(String taskId) => ConsumedInputVersion(
  key: taskOutputVersionKey(taskId),
  version: 1,
  digest: 'sha256:$taskId',
);

ClaimTaskAttemptRequest _claim(
  ValidatedPlan plan,
  String taskId, {
  int attempt = 1,
  required int sequence,
  required List<ConsumedInputVersion> reads,
}) => ClaimTaskAttemptRequest(
  expectedRevision: plan.turn.revision,
  expectedSnapshotSequence: sequence,
  correlation: _correlation(plan, taskId, attempt: attempt),
  inputs: reads,
);

TaskCorrelation _correlation(
  ValidatedPlan plan,
  String taskId, {
  int attempt = 1,
}) => TaskCorrelation(
  turnId: plan.turn.turnId,
  revision: plan.turn.revision,
  taskId: taskId,
  invocationId: '$taskId-invocation-$attempt',
  requestId: '$taskId-request-$attempt',
  attempt: attempt,
  operationId: plan.tasks.firstWhere((task) => task.id == taskId).operationId,
  implementationId: 'local-worker',
  site: ExecutionSite.local,
  inputDigest: 'inputs-$taskId-$attempt',
  contractVersion: 1,
  policyVersion: plan.turn.policyVersion,
);

TaskOutcome _result(
  ValidatedPlan plan,
  String taskId, {
  required List<ConsumedInputVersion> reads,
}) {
  final operation = plan.tasks
      .firstWhere((task) => task.id == taskId)
      .operationId;
  final type = switch (operation.value) {
    'weather.forecast' => const ValueType('Forecast'),
    'soil.assess' || 'disease.lookup' => const ValueType('Advice'),
    _ => throw StateError('Unknown fixture operation'),
  };
  return TaskOutcome(
    correlation: _correlation(plan, taskId),
    status: TaskResultStatus.succeeded,
    payload: TypedValue(type: type, value: 'value-$taskId'),
    reads: reads,
    outputDigest: 'sha256:$taskId',
    producedAt: DateTime.utc(2026, 12, 16),
    implementationVersion: 'test-1',
  );
}

ValidatedPlan _plan(int revision, {String turnId = 'turn-1'}) {
  final turn = ResolvedTurn(
    turnId: turnId,
    revision: revision,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'policy-1',
  );
  return ValidatedPlan(
    turn: turn,
    catalogVersion: 1,
    tasks: [
      ValidatedTask(
        id: 'weather',
        operationId: const OperationId('weather.forecast'),
        inputs: {
          'date': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'date',
            valueType: ValueType('Date'),
          ),
        },
        dependencies: const [],
        optional: false,
      ),
      ValidatedTask(
        id: 'soil',
        operationId: const OperationId('soil.assess'),
        inputs: {
          'crop': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'crop',
            valueType: ValueType('Crop'),
          ),
          'forecast': InputBinding(
            sourceKind: InputSourceKind.taskOutput,
            sourceId: 'weather',
            valueType: ValueType('Forecast'),
          ),
        },
        dependencies: const ['weather'],
        optional: false,
      ),
      ValidatedTask(
        id: 'disease',
        operationId: const OperationId('disease.lookup'),
        inputs: {
          'crop': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'crop',
            valueType: ValueType('Crop'),
          ),
          'topic': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'topic',
            valueType: ValueType('Topic'),
          ),
        },
        dependencies: const [],
        optional: false,
      ),
    ],
  );
}
