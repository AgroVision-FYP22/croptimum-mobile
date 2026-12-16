import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2026, 12, 16, 10);

void main() {
  group('ModeResolver fixed preferences', () {
    test('resolves Mobile with local-only sites and mobile ownership', () {
      final result = ModeResolver().resolve(_request());

      expect(result, isA<ModeResolved>());
      final turn = (result as ModeResolved).turn;
      expect(turn.mode, ExecutionMode.mobile);
      expect(turn.coordinator, TurnCoordinator.mobile);
      expect(turn.allowedSites, {ExecutionSite.local});
    });

    test('a structured app operation does not require the local Planner', () {
      final result = ModeResolver().resolve(
        _request(
          profile: const TurnRequestProfile(
            structuredOperationId: 'weather.forecast',
          ),
          capabilities: _capabilities(
            localPlanner: false,
            localOperations: {'weather.forecast'},
          ),
        ),
      );
      expect((result as ModeResolved).turn.mode, ExecutionMode.mobile);
    });

    test('free-text Mobile mode requires a local Planner', () {
      final result = ModeResolver().resolve(
        _request(capabilities: _capabilities(localPlanner: false)),
      );
      expect(result, isA<ModeInfeasible>());
      expect((result as ModeInfeasible).reasons, contains(contains('Planner')));
    });

    test(
      'honors a feasible fixed preference even when other modes are feasible',
      () {
        final result = ModeResolver().resolve(
          _request(
            preference: ModePreference.cloud,
            permissions: _cloudPermissions(),
            capabilities: _capabilities(
              cloudGateway: true,
              cloudCoordinator: true,
            ),
          ),
        );
        expect((result as ModeResolved).turn.mode, ExecutionMode.cloud);
        expect((result).turn.coordinator, TurnCoordinator.cloud);
        expect((result).turn.allowedSites, {ExecutionSite.cloud});
      },
    );

    test('asks before falling back from an infeasible fixed preference', () {
      final result = ModeResolver().resolve(
        _request(
          preference: ModePreference.mobile,
          profile: const TurnRequestProfile(hasPhoto: true),
          capabilities: _capabilities(
            cloudGateway: true,
            cloudCoordinator: true,
            cloudCapabilities: {ModeCapability.photoProcessing},
          ),
          permissions: _cloudPermissions(image: true),
        ),
      );
      expect(result, isA<ModeNeedsConsent>());
      final consent = result as ModeNeedsConsent;
      expect(consent.alternatives, [ExecutionMode.hybrid, ExecutionMode.cloud]);
      expect(consent.reasons, contains(contains('photo-processing')));
    });

    test('returns infeasible when no requested mode or fallback can serve the request', () {
      final result = ModeResolver().resolve(
        _request(
          profile: const TurnRequestProfile(hasPhoto: true),
          capabilities: _capabilities(),
        ),
      );
      expect(result, isA<ModeInfeasible>());
    });
  });

  group('ModeResolver permissions and capabilities', () {
    test('Hybrid needs mobile coordination, local planning, gateway and delegation permission', () {
      final cases = [
        _request(
          preference: ModePreference.hybrid,
          capabilities: _capabilities(localCoordinator: false),
          permissions: _cloudPermissions(),
        ),
        _request(
          preference: ModePreference.hybrid,
          capabilities: _capabilities(localPlanner: false),
          permissions: _cloudPermissions(),
        ),
        _request(
          preference: ModePreference.hybrid,
          capabilities: _capabilities(cloudGateway: false),
          permissions: _cloudPermissions(),
        ),
        _request(
          preference: ModePreference.hybrid,
          capabilities: _capabilities(),
          permissions: const ExecutionPermissions(),
        ),
      ];
      for (final request in cases) {
        final result = ModeResolver().resolve(request);
        expect(result, anyOf(isA<ModeInfeasible>(), isA<ModeNeedsConsent>()));
      }
    });

    test('Hybrid can keep photo work local without image-sharing consent', () {
      final result = ModeResolver().resolve(
        _request(
          preference: ModePreference.hybrid,
          profile: const TurnRequestProfile(hasPhoto: true),
          capabilities: _capabilities(
            cloudGateway: true,
            cloudCoordinator: true,
            localCapabilities: {ModeCapability.photoProcessing},
          ),
          permissions: _cloudPermissions(),
        ),
      );
      expect((result as ModeResolved).turn.mode, ExecutionMode.hybrid);
    });

    test('Cloud mode requires cloud authorization, reachability, and coordinator readiness', () {
      final unauthenticated = ModeResolver().resolve(
        _request(
          preference: ModePreference.cloud,
          capabilities: _capabilities(
            cloudGateway: true,
            cloudCoordinator: true,
          ),
        ),
      );
      expect(unauthenticated, isA<ModeNeedsConsent>());
      expect(
        (unauthenticated as ModeNeedsConsent).reasons,
        contains(contains('authorized')),
      );

      final unreachable = ModeResolver().resolve(
        _request(
          preference: ModePreference.cloud,
          permissions: _cloudPermissions(),
          capabilities: _capabilities(cloudCoordinator: true),
        ),
      );
      expect(
        (unreachable as ModeNeedsConsent).reasons,
        contains(contains('unreachable')),
      );
    });

    test('Cloud mode enforces image, location, crop-context, history, and capability gates', () {
      final profiles = [
        const TurnRequestProfile(hasPhoto: true),
        const TurnRequestProfile(requiresLocation: true),
        const TurnRequestProfile(requiresCropContext: true),
        const TurnRequestProfile(requiresLocalHistory: true),
        const TurnRequestProfile(requiresCurrentData: true),
        const TurnRequestProfile(structuredOperationId: 'weather.forecast'),
      ];
      for (final profile in profiles) {
        final result = ModeResolver().resolve(
          _request(
            preference: ModePreference.cloud,
            permissions: _cloudPermissions(),
            profile: profile,
            capabilities: _capabilities(
              cloudGateway: true,
              cloudCoordinator: true,
            ),
          ),
        );
        expect(
          result,
          anyOf(isA<ModeNeedsConsent>(), isA<ModeInfeasible>()),
          reason: '$profile',
        );
        expect(_reasons(result), isNotEmpty, reason: '$profile');
      }
    });

    test('accepts Cloud only when every requested data class and operation is supported', () {
      final result = ModeResolver().resolve(
        _request(
          preference: ModePreference.cloud,
          permissions: _cloudPermissions(
            image: true,
            location: true,
            crop: true,
          ),
          profile: const TurnRequestProfile(
            hasPhoto: true,
            requiresCurrentData: true,
            requiresLocation: true,
            requiresCropContext: true,
            structuredOperationId: 'weather.forecast',
          ),
          capabilities: _capabilities(
            cloudGateway: true,
            cloudCoordinator: true,
            cloudCapabilities: {
              ModeCapability.photoProcessing,
              ModeCapability.currentData,
              ModeCapability.location,
              ModeCapability.cropContext,
            },
            cloudOperations: {'weather.forecast'},
          ),
        ),
      );
      expect((result as ModeResolved).turn.mode, ExecutionMode.cloud);
      expect(result.turn.permissions.shareImage, isTrue);
    });

    test('keeps local history local in Hybrid and makes Cloud infeasible', () {
      final profile = const TurnRequestProfile(requiresLocalHistory: true);
      final hybrid = ModeResolver().resolve(
        _request(
          preference: ModePreference.hybrid,
          profile: profile,
          permissions: _cloudPermissions(),
          capabilities: _capabilities(
            cloudGateway: true,
            cloudCoordinator: true,
            localCapabilities: {ModeCapability.localHistory},
          ),
        ),
      );
      expect((hybrid as ModeResolved).turn.mode, ExecutionMode.hybrid);

      final cloud = ModeResolver().resolve(
        _request(
          preference: ModePreference.cloud,
          profile: profile,
          permissions: _cloudPermissions(),
          capabilities: _capabilities(
            cloudGateway: true,
            cloudCoordinator: true,
            localCapabilities: {ModeCapability.localHistory},
          ),
        ),
      );
      expect(
        (cloud as ModeNeedsConsent).reasons,
        contains(contains('phone-local')),
      );
    });

    test('rejects stale and future capability observations', () {
      for (final age in [
        const Duration(seconds: 20),
        const Duration(seconds: -1),
      ]) {
        final result = ModeResolver().resolve(
          _request(capabilities: _capabilities(age: age)),
        );
        expect(result, isA<ModeInfeasible>());
        expect((result as ModeInfeasible).reasons, contains(contains('stale')));
      }
    });
  });

  group('ModeResolver automatic preference', () {
    test(
      'uses the documented automatic mode order when modes are feasible',
      () {
        final result = ModeResolver().resolve(
          _request(
            preference: ModePreference.automatic,
            permissions: _cloudPermissions(),
            capabilities: _capabilities(
              cloudGateway: true,
              cloudCoordinator: true,
            ),
          ),
        );
        expect((result as ModeResolved).turn.mode, ExecutionMode.hybrid);
      },
    );

    test('falls back to Cloud then Mobile only when earlier automatic options fail', () {
      final cloud = ModeResolver().resolve(
        _request(
          preference: ModePreference.automatic,
          permissions: _cloudPermissions(),
          capabilities: _capabilities(
            localCoordinator: false,
            localPlanner: false,
            cloudGateway: true,
            cloudCoordinator: true,
          ),
        ),
      );
      expect((cloud as ModeResolved).turn.mode, ExecutionMode.cloud);

      final mobile = ModeResolver().resolve(
        _request(
          preference: ModePreference.automatic,
          capabilities: _capabilities(
            localCoordinator: true,
            localPlanner: true,
          ),
        ),
      );
      expect((mobile as ModeResolved).turn.mode, ExecutionMode.mobile);
    });

    test(
      'reports every mode reason if automatic mode has no feasible choice',
      () {
        final result = ModeResolver().resolve(
          _request(
            preference: ModePreference.automatic,
            capabilities: _capabilities(
              localCoordinator: false,
              localPlanner: false,
              cloudGateway: false,
              cloudCoordinator: false,
            ),
          ),
        );
        expect(result, isA<ModeInfeasible>());
        final reasons = (result as ModeInfeasible).reasons.join(' ');
        expect(reasons, contains('hybrid'));
        expect(reasons, contains('cloud'));
        expect(reasons, contains('mobile'));
      },
    );
  });
}

List<String> _reasons(ModeResolutionResult result) => switch (result) {
  ModeNeedsConsent() => result.reasons,
  ModeInfeasible() => result.reasons,
  ModeResolved() => const [],
};

ModeResolutionRequest _request({
  ModePreference preference = ModePreference.mobile,
  TurnRequestProfile profile = const TurnRequestProfile(),
  ExecutionPermissions permissions = const ExecutionPermissions(),
  ModeCapabilities? capabilities,
}) => ModeResolutionRequest(
  turnId: 'turn-1',
  preference: preference,
  profile: profile,
  permissions: permissions,
  capabilities: capabilities ?? _capabilities(),
  now: _now,
);

ExecutionPermissions _cloudPermissions({
  bool image = false,
  bool location = false,
  bool crop = false,
}) => ExecutionPermissions(
  allowCloudDelegation: true,
  shareImage: image,
  shareLocation: location,
  shareCropContext: crop,
);

ModeCapabilities _capabilities({
  Duration age = Duration.zero,
  bool localCoordinator = true,
  bool localPlanner = true,
  bool cloudGateway = false,
  bool cloudCoordinator = false,
  Set<ModeCapability> localCapabilities = const {},
  Set<ModeCapability> cloudCapabilities = const {},
  Set<String> localOperations = const {},
  Set<String> cloudOperations = const {},
}) => ModeCapabilities(
  observedAt: _now.subtract(age),
  localCoordinatorAvailable: localCoordinator,
  localPlannerAvailable: localPlanner,
  cloudGatewayReachable: cloudGateway,
  cloudCoordinatorAvailable: cloudCoordinator,
  localCapabilities: localCapabilities,
  cloudCapabilities: cloudCapabilities,
  localOperationIds: localOperations,
  cloudOperationIds: cloudOperations,
);
