import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('ImplementationCostEstimate', () {
    test('accepts bounded measured estimate fields', () {
      final estimate = ImplementationCostEstimate(
        implementationId: 'local-weather',
        observedAt: DateTime.utc(2026),
        estimatedLatency: const Duration(seconds: 1),
        conservativeLatency: const Duration(seconds: 2),
        estimatedTransferBytes: 0,
        estimatedPeakMemoryBytes: 1024,
        qualityLoss: 0.1,
        estimatedEnergyMicrojoules: 10,
        failureRate: 0.05,
      );
      expect(estimate.qualityLoss, 0.1);
    });

    test('rejects invalid identity, negative costs and unbounded metrics', () {
      final invalidValues = [
        {'implementationId': '', 'qualityLoss': 0.0},
        {'implementationId': 'x', 'qualityLoss': -0.1},
        {'implementationId': 'x', 'qualityLoss': 1.1},
        {'implementationId': 'x', 'qualityLoss': double.nan},
        {'implementationId': 'x', 'failureRate': -0.1},
        {'implementationId': 'x', 'failureRate': 1.1},
        {'implementationId': 'x', 'failureRate': double.nan},
      ];
      for (final invalid in invalidValues) {
        expect(
          () => ImplementationCostEstimate(
            implementationId: invalid['implementationId'] as String,
            observedAt: DateTime.utc(2026),
            estimatedLatency: const Duration(seconds: 1),
            conservativeLatency: const Duration(seconds: 1),
            estimatedTransferBytes: 0,
            estimatedPeakMemoryBytes: 0,
            qualityLoss: invalid['qualityLoss'] as double? ?? 0,
            failureRate: invalid['failureRate'] as double?,
          ),
          throwsArgumentError,
        );
      }
      expect(
        () => ImplementationCostEstimate(
          implementationId: 'x',
          observedAt: DateTime.utc(2026),
          estimatedLatency: const Duration(seconds: -1),
          conservativeLatency: const Duration(seconds: 1),
          estimatedTransferBytes: 0,
          estimatedPeakMemoryBytes: 0,
          qualityLoss: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => ImplementationCostEstimate(
          implementationId: 'x',
          observedAt: DateTime.utc(2026),
          estimatedLatency: const Duration(seconds: 1),
          conservativeLatency: const Duration(seconds: 1),
          estimatedTransferBytes: -1,
          estimatedPeakMemoryBytes: 0,
          qualityLoss: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => ImplementationCostEstimate(
          implementationId: 'x',
          observedAt: DateTime.utc(2026),
          estimatedLatency: const Duration(seconds: 1),
          conservativeLatency: const Duration(seconds: 1),
          estimatedTransferBytes: 0,
          estimatedPeakMemoryBytes: -1,
          qualityLoss: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  test(
    'PlacementRequest rejects mismatched estimate and availability keys',
    () {
      final estimate = ImplementationCostEstimate(
        implementationId: 'actual-id',
        observedAt: DateTime.utc(2026),
        estimatedLatency: Duration.zero,
        conservativeLatency: Duration.zero,
        estimatedTransferBytes: 0,
        estimatedPeakMemoryBytes: 0,
        qualityLoss: 0,
      );
      final availability = ImplementationAvailability(
        implementationId: 'actual-id',
        generation: 1,
        ready: true,
        observedAt: DateTime.utc(2026),
      );
      expect(
        () => PlacementRequest(
          turn: _turn(),
          task: _task(),
          candidates: const [],
          availability: {'wrong-id': availability},
          estimates: const {},
          inputDigest: 'digest',
          contractVersion: 1,
          resources: PlacementResourceSnapshot(
            observedAt: DateTime.utc(2026),
            availableMemoryBytes: 0,
            thermalState: ThermalState.unavailable,
          ),
          network: NetworkSnapshot(
            observedAt: DateTime.utc(2026),
            connected: false,
          ),
          budget: ExecutionBudget(
            deadline: DateTime.utc(2026),
            remainingMemoryBytes: 0,
            remainingTransferBytes: 0,
            remainingAttempts: 0,
          ),
          now: DateTime.utc(2026),
          locale: 'si-LK',
        ),
        throwsArgumentError,
      );
      expect(
        () => PlacementRequest(
          turn: _turn(),
          task: _task(),
          candidates: const [],
          availability: const {},
          estimates: {'wrong-id': estimate},
          inputDigest: 'digest',
          contractVersion: 1,
          resources: PlacementResourceSnapshot(
            observedAt: DateTime.utc(2026),
            availableMemoryBytes: 0,
            thermalState: ThermalState.unavailable,
          ),
          network: NetworkSnapshot(
            observedAt: DateTime.utc(2026),
            connected: false,
          ),
          budget: ExecutionBudget(
            deadline: DateTime.utc(2026),
            remainingMemoryBytes: 0,
            remainingTransferBytes: 0,
            remainingAttempts: 0,
          ),
          now: DateTime.utc(2026),
          locale: 'si-LK',
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'PlacementDecision permits only selected results to carry site identity',
    () {
      expect(
        () => PlacementDecision(status: PlacementStatus.selected),
        throwsArgumentError,
      );
      expect(
        () => PlacementDecision(
          status: PlacementStatus.unavailable,
          implementationId: 'local',
          site: ExecutionSite.local,
          reason: 'not feasible',
        ),
        throwsArgumentError,
      );
      expect(
        () => PlacementDecision(
          status: PlacementStatus.unavailable,
          reason: 'not feasible',
          retryWhenConditionsChange: true,
        ),
        throwsArgumentError,
      );
    },
  );
}

ValidatedTask _task() => ValidatedTask(
  id: 'task',
  operationId: const OperationId('weather.forecast'),
  inputs: const {},
  dependencies: const [],
  optional: false,
);

ResolvedTurn _turn() => ResolvedTurn(
  turnId: 'turn',
  revision: 1,
  mode: ExecutionMode.mobile,
  coordinator: TurnCoordinator.mobile,
  allowedSites: const {ExecutionSite.local},
  permissions: const ExecutionPermissions(),
  policyVersion: 'policy-v1',
);
