import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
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
