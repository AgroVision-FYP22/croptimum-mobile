import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('ResolvedTurn', () {
    test('accepts a local-only mobile turn', () {
      final turn = ResolvedTurn(
        turnId: 'turn-1',
        revision: 1,
        mode: ExecutionMode.mobile,
        coordinator: TurnCoordinator.mobile,
        allowedSites: const {ExecutionSite.local},
        permissions: const ExecutionPermissions(),
        policyVersion: 'policy-1',
      );

      expect(turn.allowedSites, {ExecutionSite.local});
    });

    test('rejects modes whose coordinator or allowed sites disagree', () {
      expect(
        () => ResolvedTurn(
          turnId: 'turn-1',
          revision: 1,
          mode: ExecutionMode.mobile,
          coordinator: TurnCoordinator.cloud,
          allowedSites: const {ExecutionSite.local},
          permissions: const ExecutionPermissions(),
          policyVersion: 'policy-1',
        ),
        throwsArgumentError,
      );
      expect(
        () => ResolvedTurn(
          turnId: 'turn-1',
          revision: 1,
          mode: ExecutionMode.mobile,
          coordinator: TurnCoordinator.mobile,
          allowedSites: const {ExecutionSite.local, ExecutionSite.cloud},
          permissions: const ExecutionPermissions(),
          policyVersion: 'policy-1',
        ),
        throwsArgumentError,
      );
    });

    test('requires explicit delegation permission for a hybrid turn', () {
      expect(
        () => ResolvedTurn(
          turnId: 'turn-1',
          revision: 1,
          mode: ExecutionMode.hybrid,
          coordinator: TurnCoordinator.mobile,
          allowedSites: const {ExecutionSite.local, ExecutionSite.cloud},
          permissions: const ExecutionPermissions(),
          policyVersion: 'policy-1',
        ),
        throwsArgumentError,
      );
    });
  });

  group('Operation and catalog contracts', () {
    test('requires a human-readable operation summary and unique ports', () {
      expect(
        () => OperationSpec(
          id: const OperationId('crop.inspect'),
          summary: ' ',
          inputs: const [],
          outputType: const ValueType('Advice'),
          contractVersion: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => OperationSpec(
          id: const OperationId('crop.inspect'),
          summary: 'Inspect crop health.',
          inputs: const [
            InputPortSpec(
              name: 'crop',
              type: ValueType('Crop'),
              required: true,
            ),
            InputPortSpec(
              name: 'crop',
              type: ValueType('Crop'),
              required: true,
            ),
          ],
          outputType: const ValueType('Advice'),
          contractVersion: 1,
        ),
        throwsArgumentError,
      );
    });

    test('binds a mode-filtered catalog to one immutable turn revision', () {
      final turn = _mobileTurn();
      final catalog = _catalog(turn);

      expect(
        () => PlanningRequest(
          turn: turn,
          question: 'Question',
          catalog: _catalog(_mobileTurn(revision: 2)),
          inputs: const [],
          locale: 'en-LK',
          deadline: DateTime.now().add(const Duration(seconds: 2)),
          cancellation: Future<void>.value(),
        ),
        throwsArgumentError,
      );
      expect(catalog.revision, 1);
    });
  });

  group('TaskOutcome', () {
    test('requires a payload on success and a failure on terminal failure', () {
      final correlation = _correlation();
      expect(
        () => TaskOutcome(
          correlation: correlation,
          status: TaskResultStatus.succeeded,
          payload: const TypedValue(type: ValueType('Advice'), value: 'advice'),
          producedAt: DateTime.now(),
          implementationVersion: '1.0',
        ),
        throwsArgumentError,
      );
      expect(
        () => TaskOutcome(
          correlation: correlation,
          status: TaskResultStatus.failed,
          producedAt: DateTime.now(),
          implementationVersion: '1.0',
        ),
        throwsArgumentError,
      );
    });

    test('partial results carry a payload and at least one explicit gap', () {
      final result = TaskOutcome(
        correlation: _correlation(),
        status: TaskResultStatus.partial,
        payload: const TypedValue(
          type: ValueType('Advice'),
          value: 'qualified',
        ),
        gaps: const ['Current soil moisture unavailable.'],
        outputDigest: 'sha256:qualified',
        producedAt: DateTime.now(),
        implementationVersion: '1.0',
      );

      expect(result.status, TaskResultStatus.partial);
      expect(result.gaps, hasLength(1));
    });

    test('rejects a partial result that hides its gap', () {
      expect(
        () => TaskOutcome(
          correlation: _correlation(),
          status: TaskResultStatus.partial,
          payload: const TypedValue(
            type: ValueType('Advice'),
            value: 'qualified',
          ),
          outputDigest: 'sha256:qualified',
          producedAt: DateTime.now(),
          implementationVersion: '1.0',
        ),
        throwsArgumentError,
      );
    });
  });

  group('TaskPlacementDecision', () {
    test('requires a compatible implementation for selected placement', () {
      expect(
        () => TaskPlacementDecision(status: PlacementStatus.selected),
        throwsArgumentError,
      );
      expect(
        () => TaskPlacementDecision(
          status: PlacementStatus.wait,
          implementationId: 'worker',
          site: ExecutionSite.local,
          reason: 'Waiting.',
        ),
        throwsArgumentError,
      );
    });

    test('only a wait decision can request reconsideration', () {
      expect(
        () => TaskPlacementDecision(
          status: PlacementStatus.unavailable,
          reason: 'No compatible implementation.',
          retryWhenConditionsChange: true,
        ),
        throwsArgumentError,
      );
    });
  });
  test('ConsumedInputVersion validates with ArgumentError, not assert', () {
    expect(
      () => ConsumedInputVersion(key: '', version: 1, digest: 'd'),
      throwsArgumentError,
    );
    expect(
      () => ConsumedInputVersion(key: 'k', version: 0, digest: 'd'),
      throwsArgumentError,
    );
    expect(
      () => ConsumedInputVersion(key: 'k', version: 1, digest: ''),
      throwsArgumentError,
    );
    final valid = ConsumedInputVersion(key: 'k', version: 1, digest: 'd');
    expect(valid.key, 'k');
  });

  test('TaskRecordSnapshot carries an optional retryAt', () {
    final retryAt = DateTime.utc(2026, 12, 16, 10);
    final record = TaskRecordSnapshot(
      taskId: 'weather',
      state: TaskState.waiting,
      dependencies: const [],
      consumedInputs: const [],
      retryAt: retryAt,
    );
    expect(record.retryAt, retryAt);
    expect(
      TaskRecordSnapshot(
        taskId: 'weather',
        state: TaskState.pending,
        dependencies: const [],
        consumedInputs: const [],
      ).retryAt,
      isNull,
    );
  });
}

ResolvedTurn _mobileTurn({int revision = 1}) => ResolvedTurn(
  turnId: 'turn-1',
  revision: revision,
  mode: ExecutionMode.mobile,
  coordinator: TurnCoordinator.mobile,
  allowedSites: const {ExecutionSite.local},
  permissions: const ExecutionPermissions(),
  policyVersion: 'policy-1',
);

OperationCatalog _catalog(ResolvedTurn turn) => OperationCatalog(
  turnId: turn.turnId,
  revision: turn.revision,
  mode: turn.mode,
  policyVersion: turn.policyVersion,
  version: 1,
  operations: [
    OperationSpec(
      id: const OperationId('crop.inspect'),
      summary: 'Inspect crop health.',
      inputs: const [],
      outputType: const ValueType('Advice'),
      contractVersion: 1,
    ),
  ],
);

TaskCorrelation _correlation() => TaskCorrelation(
  turnId: 'turn-1',
  revision: 1,
  taskId: 'task-1',
  invocationId: 'invocation-1',
  requestId: 'request-1',
  attempt: 1,
  operationId: const OperationId('crop.inspect'),
  implementationId: 'local-worker',
  site: ExecutionSite.local,
  inputDigest: 'digest',
  contractVersion: 1,
  policyVersion: 'policy-1',
);
