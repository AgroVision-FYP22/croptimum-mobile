import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/mode_samples.dart';

void main() {
  const builder = ResolvedTurnBuilder();

  ModeDecision decision(
    ExecutionMode? mode, {
    bool needsConsent = false,
    List<String> codes = const ['pref_feasible'],
  }) =>
      ModeDecision(mode: mode, needsConsent: needsConsent, reasonCodes: codes);

  ResolvedTurn resolved(
    ExecutionMode mode, {
    UserExecutionSettings? settings,
    bool shareCropContext = false,
  }) {
    final result = builder.build(
      turnId: 'turn-1',
      decision: decision(mode),
      settings: settings ?? UserExecutionSettings(sharingPolicy: shareAll),
      shareCropContext: shareCropContext,
    );
    return (result as ModeResolved).turn;
  }

  group('ownership follows the chosen mode', () {
    test(
      'Mobile: phone coordinates, local sites only, no cloud permission',
      () {
        final turn = resolved(ExecutionMode.mobile);
        expect(turn.coordinator, TurnCoordinator.mobile);
        expect(turn.allowedSites, {ExecutionSite.local});
        expect(turn.revision, 1);
        expect(turn.policyVersion, resolvedTurnPolicyVersion);
        // Sharing settings never leak into a turn that cannot use the cloud.
        expect(turn.permissions.allowCloudDelegation, isFalse);
        expect(turn.permissions.shareImage, isFalse);
        expect(turn.permissions.shareLocation, isFalse);
      },
    );

    test(
      'Hybrid: phone still coordinates; both sites; sharing follows settings',
      () {
        final turn = resolved(ExecutionMode.hybrid);
        expect(turn.coordinator, TurnCoordinator.mobile);
        expect(turn.allowedSites, {ExecutionSite.local, ExecutionSite.cloud});
        expect(turn.permissions.allowCloudDelegation, isTrue);
        expect(turn.permissions.shareImage, isTrue);
        expect(turn.permissions.shareLocation, isTrue);
      },
    );

    test('Cloud: cloud coordinates and only cloud sites are allowed', () {
      final turn = resolved(ExecutionMode.cloud);
      expect(turn.coordinator, TurnCoordinator.cloud);
      expect(turn.allowedSites, {ExecutionSite.cloud});
      expect(turn.permissions.allowCloudDelegation, isTrue);
    });

    test('a sharing policy that forbids photos and location is respected', () {
      final turn = resolved(
        ExecutionMode.hybrid,
        settings: UserExecutionSettings(
          sharingPolicy: const SharingPolicy(
            allowPhotoUpload: false,
            allowLocation: false,
            allowHistory: true,
          ),
        ),
      );
      expect(turn.permissions.shareImage, isFalse);
      expect(turn.permissions.shareLocation, isFalse);
    });

    test('crop-context sharing is off unless the caller grants it', () {
      expect(
        resolved(ExecutionMode.hybrid).permissions.shareCropContext,
        isFalse,
      );
      expect(
        resolved(
          ExecutionMode.hybrid,
          shareCropContext: true,
        ).permissions.shareCropContext,
        isTrue,
      );
      expect(
        resolved(
          ExecutionMode.mobile,
          shareCropContext: true,
        ).permissions.shareCropContext,
        isFalse,
      );
    });

    test('a custom policy version is recorded', () {
      final result = const ResolvedTurnBuilder(policyVersion: 'mode-v9').build(
        turnId: 'turn-1',
        decision: decision(ExecutionMode.mobile),
        settings: UserExecutionSettings(),
      );
      expect((result as ModeResolved).turn.policyVersion, 'mode-v9');
    });
  });

  group('non-resolved outcomes', () {
    test('no mode becomes infeasible and keeps the reason codes', () {
      final result = builder.build(
        turnId: 'turn-1',
        decision: decision(null, codes: const ['cannot_plan', 'no_mode']),
        settings: UserExecutionSettings(),
      );
      expect(result, isA<ModeInfeasible>());
      expect((result as ModeInfeasible).reasons, ['cannot_plan', 'no_mode']);
    });

    test('a mode awaiting consent creates no turn', () {
      final result = builder.build(
        turnId: 'turn-1',
        decision: decision(
          ExecutionMode.cloud,
          needsConsent: true,
          codes: const ['pref_infeasible', 'fallback_used'],
        ),
        settings: UserExecutionSettings(),
      );
      expect(result, isA<ModeNeedsConsent>());
      final consent = result as ModeNeedsConsent;
      expect(consent.alternatives, [ExecutionMode.cloud]);
      expect(consent.reasons, ['pref_infeasible', 'fallback_used']);
    });

    test('an empty turn id is a caller bug and throws', () {
      expect(
        () => builder.build(
          turnId: '  ',
          decision: decision(ExecutionMode.mobile),
          settings: UserExecutionSettings(),
        ),
        throwsArgumentError,
      );
    });
  });

  group('with the real ExecutionModeResolver', () {
    ModeResolutionResult run(
      UserExecutionSettings settings, {
      bool gateway = false,
      RequestProfile? request,
      PlanningCapability? plan,
    }) {
      final decision =
          ExecutionModeResolver(ModeConfig(gatewayConfigured: gateway)).resolve(
            request ?? profile(),
            settings,
            snap(),
            planning: plan ?? planning(),
          );
      return builder.build(
        turnId: 'turn-1',
        decision: decision,
        settings: settings,
      );
    }

    test(
      'phase 1: a Mobile preference resolves to a phone-owned local turn',
      () {
        final turn = (run(UserExecutionSettings()) as ModeResolved).turn;
        expect(turn.mode, ExecutionMode.mobile);
        expect(turn.coordinator, TurnCoordinator.mobile);
        expect(turn.allowedSites, {ExecutionSite.local});
      },
    );

    test('phase 1: a Hybrid preference is infeasible without a gateway', () {
      final result = run(
        UserExecutionSettings(preference: ModePreference.hybrid),
      );
      expect(result, isA<ModeInfeasible>());
      expect(
        (result as ModeInfeasible).reasons,
        contains(ReasonCodes.gatewayNotConfigured),
      );
    });

    test('a configured gateway lets Hybrid resolve with delegation', () {
      final turn = (run(
        UserExecutionSettings(
          preference: ModePreference.hybrid,
          sharingPolicy: shareAll,
        ),
        gateway: true,
      ) as ModeResolved).turn;
      expect(turn.mode, ExecutionMode.hybrid);
      expect(turn.coordinator, TurnCoordinator.mobile);
      expect(turn.permissions.allowCloudDelegation, isTrue);
    });

    test(
      'a Hybrid turn the phone cannot plan moves to Cloud without asking',
      () {
        final turn = (run(
          UserExecutionSettings(
            preference: ModePreference.hybrid,
            sharingPolicy: shareAll,
          ),
          gateway: true,
          plan: planning(slmInstalled: false),
        ) as ModeResolved).turn;
        expect(turn.mode, ExecutionMode.cloud);
        expect(turn.coordinator, TurnCoordinator.cloud);
      },
    );

    test('leaving Mobile for Cloud needs consent unless automatic', () {
      // Low local coverage makes Mobile infeasible; Cloud is the fallback.
      final asks = run(
        UserExecutionSettings(
          fallbackOrder: const [ExecutionMode.cloud],
          sharingPolicy: shareAll,
        ),
        gateway: true,
        request: profile(localCoverage: 0.2),
      );
      expect(asks, isA<ModeNeedsConsent>());
      expect((asks as ModeNeedsConsent).alternatives, [ExecutionMode.cloud]);

      final silent = run(
        UserExecutionSettings(
          fallbackOrder: const [ExecutionMode.cloud],
          automaticFallback: true,
          sharingPolicy: shareAll,
        ),
        gateway: true,
        request: profile(localCoverage: 0.2),
      );
      expect((silent as ModeResolved).turn.mode, ExecutionMode.cloud);
    });
  });
}
