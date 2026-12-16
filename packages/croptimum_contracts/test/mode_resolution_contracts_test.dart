import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('ModeCapabilities snapshots are immutable', () {
    final local = <ModeCapability>{ModeCapability.currentData};
    final operations = <String>{'weather.forecast'};
    final capabilities = ModeCapabilities(
      observedAt: DateTime.utc(2026),
      localCoordinatorAvailable: true,
      localPlannerAvailable: true,
      cloudGatewayReachable: false,
      cloudCoordinatorAvailable: false,
      localCapabilities: local,
      localOperationIds: operations,
    );
    local.clear();
    operations.clear();

    expect(capabilities.localCapabilities, {ModeCapability.currentData});
    expect(capabilities.localOperationIds, {'weather.forecast'});
    expect(
      () => capabilities.localOperationIds.add('soil.test'),
      throwsUnsupportedError,
    );
  });

  test('ModeNeedsConsent requires alternatives and actionable reasons', () {
    expect(
      () => ModeNeedsConsent(alternatives: const [], reasons: const ['no']),
      throwsArgumentError,
    );
    expect(
      () => ModeNeedsConsent(
        alternatives: const [ExecutionMode.mobile],
        reasons: const [],
      ),
      throwsArgumentError,
    );
    final result = ModeNeedsConsent(
      alternatives: const [ExecutionMode.mobile],
      reasons: const ['Photo processing is unavailable locally.'],
    );
    expect(result.alternatives, [ExecutionMode.mobile]);
    expect(
      () => ModeNeedsConsent(
        alternatives: const [ExecutionMode.mobile, ExecutionMode.mobile],
        reasons: const ['unavailable'],
      ),
      throwsArgumentError,
    );
    expect(() => ModeInfeasible(reasons: const []), throwsArgumentError);
  });

  test('Cloud-owned ResolvedTurn requires cloud authorization', () {
    expect(
      () => ResolvedTurn(
        turnId: 'turn',
        revision: 1,
        mode: ExecutionMode.cloud,
        coordinator: TurnCoordinator.cloud,
        allowedSites: const {ExecutionSite.cloud},
        permissions: const ExecutionPermissions(),
        policyVersion: 'mode-v1',
      ),
      throwsArgumentError,
    );
  });
}
