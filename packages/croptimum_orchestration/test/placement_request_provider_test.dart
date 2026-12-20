import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2026, 12, 16, 10);

void main() {
  group('CatalogPlacementRequestProvider', () {
    test(
      'derives contract version and privacy classes from bound input ports',
      () async {
        final task = _task();
        final provider = CatalogPlacementRequestProvider(
          _ContextSource(_context()),
        );

        final request = await provider.create(task, _snapshot());

        expect(request.task, same(task));
        expect(request.contractVersion, 4);
        expect(request.requiredPrivacyClasses, {'image'});
        expect(request.candidates.single.implementationId, 'local-photo');
      },
    );

    test('rejects a context from a different turn revision', () async {
      final badContext = _context(
        turn: _turn(revision: 2),
        catalog: _catalog(_turn(revision: 2)),
      );
      final provider = CatalogPlacementRequestProvider(
        _ContextSource(badContext),
      );

      await expectLater(
        provider.create(_task(), _snapshot()),
        throwsStateError,
      );
    });

    test('rejects a task whose operation is not in the turn catalog', () async {
      final task = _task(operationId: const OperationId('unknown.operation'));
      final provider = CatalogPlacementRequestProvider(
        _ContextSource(_context()),
      );

      await expectLater(provider.create(task, _snapshot()), throwsStateError);
    });

    test('rejects bindings that do not match catalog input ports', () async {
      final task = _task(includeUnexpectedPort: true);
      final provider = CatalogPlacementRequestProvider(
        _ContextSource(_context()),
      );

      await expectLater(provider.create(task, _snapshot()), throwsStateError);
    });

    test('rejects Cloud-owned context instead of building a mobile placement request', () async {
      final cloudTurn = _turn(
        mode: ExecutionMode.cloud,
        permissions: const ExecutionPermissions(allowCloudDelegation: true),
      );
      final provider = CatalogPlacementRequestProvider(
        _ContextSource(_context(turn: cloudTurn, catalog: _catalog(cloudTurn))),
      );

      await expectLater(
        provider.create(_task(), _snapshot()),
        throwsStateError,
      );
    });
  });
}

class _ContextSource implements PlacementRuntimeContextSource {
  const _ContextSource(this.context);

  final PlacementRuntimeContext context;

  @override
  Future<PlacementRuntimeContext> read(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async => context;
}

PlacementRuntimeContext _context({
  ResolvedTurn? turn,
  OperationCatalog? catalog,
}) => PlacementRuntimeContext(
  turn: turn ?? _turn(),
  catalog: catalog ?? _catalog(_turn()),
  candidates: [
    ImplementationDescriptor(
      implementationId: 'local-photo',
      operationId: const OperationId('crop.inspect'),
      site: ExecutionSite.local,
      contractVersion: 4,
      implementationVersion: '1',
      privacyClasses: const {'image'},
    ),
  ],
  availability: {
    'local-photo': ImplementationAvailability(
      implementationId: 'local-photo',
      generation: 1,
      ready: true,
      observedAt: _now,
    ),
  },
  inputDigest: 'digest-v1',
  resources: PlacementResourceSnapshot(
    observedAt: _now,
    availableMemoryBytes: 100000,
    thermalState: ThermalState.nominal,
  ),
  network: NetworkSnapshot(observedAt: _now, connected: false),
  budget: ExecutionBudget(
    deadline: _now.add(const Duration(minutes: 1)),
    remainingMemoryBytes: 100000,
    remainingTransferBytes: 1000,
    remainingAttempts: 1,
  ),
  now: _now,
  locale: 'si-LK',
  estimates: {
    'local-photo': ImplementationCostEstimate(
      implementationId: 'local-photo',
      observedAt: _now,
      estimatedLatency: const Duration(seconds: 2),
      conservativeLatency: const Duration(seconds: 3),
      estimatedTransferBytes: 0,
      estimatedPeakMemoryBytes: 100,
      qualityLoss: 0.1,
    ),
  },
);

OperationCatalog _catalog(ResolvedTurn turn) => OperationCatalog(
  turnId: turn.turnId,
  revision: turn.revision,
  mode: turn.mode,
  policyVersion: turn.policyVersion,
  version: 3,
  operations: [
    OperationSpec(
      id: const OperationId('crop.inspect'),
      summary: 'Inspect the crop photo.',
      inputs: const [
        InputPortSpec(
          name: 'photo',
          type: ValueType('Photo'),
          required: true,
          privacyClass: 'image',
        ),
        InputPortSpec(
          name: 'crop',
          type: ValueType('Crop'),
          required: false,
          privacyClass: 'crop_context',
        ),
      ],
      outputType: ValueType('Finding'),
      contractVersion: 4,
    ),
  ],
);

ValidatedTask _task({
  OperationId operationId = const OperationId('crop.inspect'),
  bool includeUnexpectedPort = false,
}) => ValidatedTask(
  id: 'task-1',
  operationId: operationId,
  inputs: {
    'photo': InputBinding(
      sourceKind: InputSourceKind.turnInput,
      sourceId: 'photo-input',
      valueType: const ValueType('Photo'),
    ),
    'crop': InputBinding(
      sourceKind: InputSourceKind.absentOptional,
      valueType: ValueType('Crop'),
    ),
    if (includeUnexpectedPort)
      'unexpected': InputBinding(
        sourceKind: InputSourceKind.turnInput,
        sourceId: 'other',
        valueType: const ValueType('Other'),
      ),
  },
  dependencies: const [],
  optional: false,
);

WorkflowSnapshot _snapshot() => WorkflowSnapshot(
  turnId: 'turn-1',
  revision: 1,
  sequence: 0,
  tasks: const [],
  acceptedResults: const {},
);

ResolvedTurn _turn({
  int revision = 1,
  ExecutionMode mode = ExecutionMode.mobile,
  ExecutionPermissions permissions = const ExecutionPermissions(),
}) => ResolvedTurn(
  turnId: 'turn-1',
  revision: revision,
  mode: mode,
  coordinator: mode == ExecutionMode.cloud
      ? TurnCoordinator.cloud
      : TurnCoordinator.mobile,
  allowedSites: switch (mode) {
    ExecutionMode.mobile => const {ExecutionSite.local},
    ExecutionMode.hybrid => const {ExecutionSite.local, ExecutionSite.cloud},
    ExecutionMode.cloud => const {ExecutionSite.cloud},
  },
  permissions: mode != ExecutionMode.mobile && !permissions.allowCloudDelegation
      ? const ExecutionPermissions(allowCloudDelegation: true)
      : permissions,
  policyVersion: 'mode-v1',
);
