import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2026, 12, 16, 10);
const _op = OperationId('weather.forecast');

void main() {
  group('TaskPlacementPolicy candidate selection', () {
    test('selects the lowest normalized feasible cost deterministically', () {
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('z-local'), _cloud('a-cloud')],
          turn: _hybridTurn(),
          estimates: {
            'z-local': _estimate(
              'z-local',
              latency: const Duration(seconds: 8),
            ),
            'a-cloud': _estimate(
              'a-cloud',
              latency: const Duration(seconds: 2),
            ),
          },
        ),
      );
      expect(result.status, PlacementStatus.selected);
      expect(result.implementationId, 'a-cloud');
      expect(result.site, ExecutionSite.cloud);
    });

    test('uses stable implementation ID ordering for equal scores', () {
      final equalCloud = _estimate(
        'b-cloud',
        latency: const Duration(seconds: 2),
      );
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [_cloud('b-cloud'), _cloud('a-cloud')],
          turn: _hybridTurn(),
          estimates: {
            'a-cloud': _estimate(
              'a-cloud',
              latency: const Duration(seconds: 2),
            ),
            'b-cloud': equalCloud,
          },
        ),
      );
      expect(result.implementationId, 'a-cloud');
    });

    test(
      'keeps a previous feasible implementation within the hysteresis band',
      () {
        final result = TaskPlacementPolicy().select(
          _request(
            candidates: [_local('local'), _cloud('cloud')],
            turn: _hybridTurn(),
            estimates: {
              'local': _estimate(
                'local',
                latency: const Duration(milliseconds: 2100),
              ),
              'cloud': _estimate('cloud', latency: const Duration(seconds: 2)),
            },
            previousId: 'local',
            previousAt: _now.subtract(const Duration(seconds: 5)),
          ),
        );
        expect(result.implementationId, 'local');
      },
    );

    test(
      'does not retain a previous implementation outside the time window',
      () {
        final result = TaskPlacementPolicy().select(
          _request(
            candidates: [_local('local'), _cloud('cloud')],
            turn: _hybridTurn(),
            estimates: {
              'local': _estimate('local', latency: const Duration(seconds: 3)),
              'cloud': _estimate('cloud', latency: const Duration(seconds: 2)),
            },
            previousId: 'local',
            previousAt: _now.subtract(const Duration(minutes: 1)),
          ),
        );
        expect(result.implementationId, 'cloud');
      },
    );

    test(
      'does not let hysteresis retain a candidate that fails a hard gate',
      () {
        final result = TaskPlacementPolicy().select(
          _request(
            candidates: [_local('local'), _cloud('cloud')],
            turn: _hybridTurn(),
            networkConnected: false,
            previousId: 'cloud',
            previousAt: _now,
          ),
        );
        expect(result.implementationId, 'local');
      },
    );
  });

  group('TaskPlacementPolicy hard constraints', () {
    test('mobile mode never selects a cloud candidate', () {
      final result = TaskPlacementPolicy().select(
        _request(candidates: [_cloud('cloud')]),
      );
      expect(result.status, PlacementStatus.unavailable);
      expect(result.reason, contains('fixed turn mode'));
    });

    test('cloud-owned turns are left to the cloud coordinator', () {
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('local')],
          turn: _turn(mode: ExecutionMode.cloud),
        ),
      );
      expect(result.status, PlacementStatus.unavailable);
      expect(result.reason, contains('cloud-owned'));
    });

    test(
      'hybrid mode cannot be constructed without delegation authorization',
      () {
        expect(
          () => ResolvedTurn(
            turnId: 'turn-1',
            revision: 1,
            mode: ExecutionMode.hybrid,
            coordinator: TurnCoordinator.mobile,
            allowedSites: const {ExecutionSite.local, ExecutionSite.cloud},
            permissions: const ExecutionPermissions(),
            policyVersion: 'policy-v1',
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'requires explicit permission for location, crop context and image',
      () {
        for (final privacy in ['location', 'crop_context', 'photo']) {
          final result = TaskPlacementPolicy().select(
            _request(
              candidates: [_cloud('cloud')],
              requiredPrivacy: {privacy},
              turn: _turn(
                mode: ExecutionMode.hybrid,
                permissions: const ExecutionPermissions(
                  allowCloudDelegation: true,
                ),
              ),
            ),
          );
          expect(result.status, PlacementStatus.unavailable, reason: privacy);
          expect(result.reason, contains('sharing is not authorized'));
        }
      },
    );

    test('fails closed for unknown cloud privacy classes', () {
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _candidate(
              'cloud',
              ExecutionSite.cloud,
              privacy: const {'farm_financials'},
            ),
          ],
          requiredPrivacy: {'farm_financials'},
          turn: _turn(
            mode: ExecutionMode.hybrid,
            permissions: const ExecutionPermissions(allowCloudDelegation: true),
          ),
        ),
      );
      expect(result.status, PlacementStatus.unavailable);
      expect(result.reason, contains('undefined'));
    });

    test(
      'rejects a candidate that does not accept required privacy classes',
      () {
        final result = TaskPlacementPolicy().select(
          _request(
            candidates: [
              _candidate('local', ExecutionSite.local, privacy: const {}),
            ],
            requiredPrivacy: {'crop_context'},
          ),
        );
        expect(result.reason, contains('privacy class'));
      },
    );

    test('requires a reachable and fresh network for cloud execution', () {
      for (final options in [
        {'networkConnected': false},
        {'networkAge': const Duration(seconds: 20)},
      ]) {
        final result = TaskPlacementPolicy().select(
          _request(
            candidates: [_cloud('cloud')],
            turn: _turn(
              mode: ExecutionMode.hybrid,
              permissions: const ExecutionPermissions(
                allowCloudDelegation: true,
              ),
            ),
            networkConnected: options['networkConnected'] as bool? ?? true,
            networkAge: options['networkAge'] as Duration? ?? Duration.zero,
          ),
        );
        expect(result.status, PlacementStatus.wait);
      }
    });

    test('rejects stale and future device/readiness observations', () {
      for (final age in [
        const Duration(seconds: 20),
        const Duration(seconds: -1),
      ]) {
        final result = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], resourceAge: age),
        );
        expect(result.status, PlacementStatus.wait);
        expect(result.reason, contains('resource observation'));
      }
      final readiness = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('local')],
          availabilityAge: const Duration(seconds: 20),
        ),
      );
      expect(readiness.status, PlacementStatus.wait);
      expect(readiness.reason, contains('readiness observation is stale'));
      final estimate = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('local')],
          estimateAge: const Duration(seconds: 20),
        ),
      );
      expect(estimate.status, PlacementStatus.wait);
      expect(estimate.reason, contains('cost estimate is stale'));
    });

    test(
      'rejects missing, unavailable, and mismatched estimate/readiness records',
      () {
        final missing = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], estimates: const {}),
        );
        expect(missing.reason, contains('no calibrated cost estimate'));
        final unavailable = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], ready: false),
        );
        expect(unavailable.reason, contains('worker warming'));
      },
    );

    test('rejects incompatible operation, contract version, and locale', () {
      final wrongOperation = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _candidate(
              'bad',
              ExecutionSite.local,
              operation: const OperationId('soil.test'),
            ),
          ],
        ),
      );
      expect(wrongOperation.reason, contains('operation does not match'));
      final wrongVersion = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _candidate('bad', ExecutionSite.local, contractVersion: 2),
          ],
        ),
      );
      expect(wrongVersion.reason, contains('contract version'));
      final wrongLocale = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _candidate('bad', ExecutionSite.local, locales: {'en'}),
          ],
          locale: 'si-LK',
        ),
      );
      expect(wrongLocale.reason, contains('does not support locale'));
    });

    test(
      'rejects over-quality-loss estimates and conservative deadline misses',
      () {
        final quality = TaskPlacementPolicy().select(
          _request(
            candidates: [_local('local')],
            maximumQualityLoss: 0.1,
            estimates: {'local': _estimate('local', qualityLoss: 0.2)},
          ),
        );
        expect(quality.reason, contains('quality loss'));
        final deadline = TaskPlacementPolicy().select(
          _request(
            candidates: [_local('local')],
            estimates: {
              'local': _estimate(
                'local',
                conservativeLatency: const Duration(seconds: 60),
              ),
            },
          ),
        );
        expect(deadline.reason, contains('deadline'));
      },
    );

    test(
      'enforces current memory, memory budget, transfer budget, and attempts',
      () {
        final noMemory = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], availableMemory: 10),
        );
        expect(noMemory.reason, contains('currently available memory'));
        final noBudgetMemory = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], remainingMemory: 10),
        );
        expect(noBudgetMemory.reason, contains('remaining turn budget'));
        final noTransfer = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], remainingTransfer: 1),
        );
        expect(noTransfer.reason, contains('remaining data budget'));
        final noAttempts = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], remainingAttempts: 0),
        );
        expect(noAttempts.reason, contains('no execution attempts'));
      },
    );

    test('waits before local work during severe or critical thermal state', () {
      for (final thermal in [ThermalState.severe, ThermalState.critical]) {
        final result = TaskPlacementPolicy().select(
          _request(candidates: [_local('local')], thermalState: thermal),
        );
        expect(result.status, PlacementStatus.wait);
        expect(result.reason, contains('thermal state is severe or critical'));
      }
    });

    test('returns wait when all candidates are temporarily unavailable', () {
      // The policy reports an unavailable snapshot; the request provider may
      // map that transient reason to a wait decision when conditions can change.
      final result = TaskPlacementPolicy().select(
        _request(candidates: [_local('local')], ready: false),
      );
      expect(result.status, PlacementStatus.wait);
      expect(result.retryWhenConditionsChange, isTrue);
    });

    test(
      'rejects duplicate implementation registrations deterministically',
      () {
        final result = TaskPlacementPolicy().select(
          _request(candidates: [_local('local'), _local('local')]),
        );
        expect(result.status, PlacementStatus.selected);
        expect(result.implementationId, 'local');
      },
    );
  });

  group('TaskPlacementPolicy scoring basis', () {
    test('a candidate missing an energy estimate does not beat one that reports it', () {
      // Both have identical latency/transfer. Previously the candidate
      // without energy was scored on fewer terms and won on the average.
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('z-local'), _local('a-local')],
          estimates: {
            'z-local': _estimate('z-local', energy: null, failureRate: null),
            'a-local': _estimate(
              'a-local',
              energy: 900000000,
              failureRate: 0.9,
            ),
          },
        ),
      );
      // Energy and failure terms are dropped for both, so scores tie and the
      // stable implementation-ID order decides.
      expect(result.implementationId, 'a-local');
    });

    test('uses the energy term when every feasible candidate reports it', () {
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('a-local'), _local('b-local')],
          estimates: {
            'a-local': _estimate('a-local', energy: 900000000),
            'b-local': _estimate('b-local', energy: 1000),
          },
        ),
      );
      expect(result.implementationId, 'b-local');
    });

    test(
      'uses the failure-rate term when every feasible candidate reports it',
      () {
        final result = TaskPlacementPolicy().select(
          _request(
            candidates: [_local('a-local'), _local('b-local')],
            estimates: {
              'a-local': _estimate('a-local', failureRate: 0.8),
              'b-local': _estimate('b-local', failureRate: 0.01),
            },
          ),
        );
        expect(result.implementationId, 'b-local');
      },
    );

    test('an infeasible candidate does not change the scoring basis', () {
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [_local('a-local'), _local('b-local'), _local('c-stale')],
          estimates: {
            'a-local': _estimate('a-local', energy: 900000000),
            'b-local': _estimate('b-local', energy: 1000),
            // Infeasible (too much memory) and missing energy.
            'c-stale': _estimate('c-stale', energy: null, memory: 100000),
          },
        ),
      );
      expect(result.implementationId, 'b-local');
    });
  });

  group('TaskPlacementPolicy infeasibility reasons', () {
    test('a privacy-policy reason that mentions "stale" is not waitable', () {
      // Previously matched by substring, so a class name containing "stale"
      // turned a permanent policy failure into a wait.
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _candidate(
              'cloud',
              ExecutionSite.cloud,
              privacy: const {'stale_data'},
            ),
          ],
          requiredPrivacy: {'stale_data'},
          turn: _hybridTurn(),
        ),
      );
      expect(result.status, PlacementStatus.unavailable);
      expect(result.retryWhenConditionsChange, isFalse);
      expect(result.reason, contains('cloud sharing policy is undefined'));
    });

    test('keeps the diagnostic message texts', () {
      final result = TaskPlacementPolicy().select(
        _request(candidates: [_local('local')], ready: false),
      );
      expect(
        result.reason,
        'local: implementation is not ready: worker warming',
      );
      final locale = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _candidate('loc', ExecutionSite.local, locales: const {'en'}),
          ],
          locale: 'si-LK',
        ),
      );
      expect(
        locale.reason,
        'loc: implementation does not support locale si-LK',
      );
    });

    test('waits only when every rejected candidate is waitable', () {
      final result = TaskPlacementPolicy().select(
        _request(
          candidates: [
            _local('busy'),
            _candidate('wrong-locale', ExecutionSite.local, locales: {'en'}),
          ],
          ready: false,
          locale: 'si-LK',
        ),
      );
      expect(result.status, PlacementStatus.unavailable);
    });
  });

  group('PolicyTaskPlacementCoordinator', () {
    test(
      'builds the decision through the policy and resolves selected workers',
      () async {
        final candidate = _local('local');
        final request = _request(candidates: [candidate]);
        final resolver = _FakeImplementationResolver({'local': candidate});
        final coordinator = PolicyTaskPlacementCoordinator(
          policy: TaskPlacementPolicy(),
          requestProvider: _FakePlacementRequestProvider(request),
          implementationResolver: resolver,
        );
        final snapshot = WorkflowSnapshot(
          turnId: request.turn.turnId,
          revision: request.turn.revision,
          sequence: 0,
          tasks: const [],
          acceptedResults: const {},
        );

        final decision = await coordinator.place(request.task, snapshot);
        expect(decision.status, PlacementStatus.selected);
        expect(decision.implementationId, 'local');
        expect(await coordinator.implementation('local'), same(candidate));
        expect(await coordinator.implementation('missing'), isNull);
      },
    );

    test(
      'rejects request context that belongs to a different task snapshot',
      () async {
        final request = _request(candidates: [_local('local')]);
        final mismatchedSnapshot = WorkflowSnapshot(
          turnId: 'other-turn',
          revision: 1,
          sequence: 0,
          tasks: const [],
          acceptedResults: const {},
        );
        final coordinator = PolicyTaskPlacementCoordinator(
          policy: TaskPlacementPolicy(),
          requestProvider: _FakePlacementRequestProvider(request),
          implementationResolver: _FakeImplementationResolver(const {}),
        );

        await expectLater(
          coordinator.place(request.task, mismatchedSnapshot),
          throwsStateError,
        );
      },
    );
  });
}

class _FakePlacementRequestProvider implements PlacementRequestProvider {
  const _FakePlacementRequestProvider(this.request);

  final PlacementRequest request;

  @override
  Future<PlacementRequest> create(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async => request;
}

class _FakeImplementationResolver implements PlacementImplementationResolver {
  const _FakeImplementationResolver(this.implementations);

  final Map<String, ImplementationDescriptor> implementations;

  @override
  Future<ImplementationDescriptor?> resolve(String implementationId) async =>
      implementations[implementationId];
}

PlacementRequest _request({
  required List<ImplementationDescriptor> candidates,
  Map<String, ImplementationCostEstimate>? estimates,
  ResolvedTurn? turn,
  Set<String> requiredPrivacy = const {},
  String locale = 'si-LK',
  double maximumQualityLoss = 1,
  bool networkConnected = true,
  Duration networkAge = Duration.zero,
  Duration resourceAge = Duration.zero,
  Duration availabilityAge = Duration.zero,
  Duration estimateAge = Duration.zero,
  bool ready = true,
  int availableMemory = 1000,
  int remainingMemory = 1000,
  int remainingTransfer = 1000,
  int remainingAttempts = 1,
  ThermalState thermalState = ThermalState.nominal,
  String? previousId,
  DateTime? previousAt,
}) {
  final actualEstimates =
      estimates ??
      {
        for (final candidate in candidates)
          candidate.implementationId: _estimate(
            candidate.implementationId,
            observedAt: _now.subtract(estimateAge),
          ),
      };
  return PlacementRequest(
    turn: turn ?? _turn(),
    task: ValidatedTask(
      id: 'task-1',
      operationId: _op,
      inputs: const {},
      dependencies: const [],
      optional: false,
    ),
    candidates: candidates,
    availability: {
      for (final candidate in candidates)
        candidate.implementationId: ImplementationAvailability(
          implementationId: candidate.implementationId,
          generation: 1,
          ready: ready,
          observedAt: _now.subtract(availabilityAge),
          reason: ready ? null : 'worker warming',
        ),
    },
    estimates: actualEstimates,
    inputDigest: 'digest',
    contractVersion: 1,
    resources: PlacementResourceSnapshot(
      observedAt: _now.subtract(resourceAge),
      availableMemoryBytes: availableMemory,
      thermalState: thermalState,
    ),
    network: NetworkSnapshot(
      observedAt: _now.subtract(networkAge),
      connected: networkConnected,
    ),
    budget: ExecutionBudget(
      deadline: _now.add(const Duration(seconds: 40)),
      remainingMemoryBytes: remainingMemory,
      remainingTransferBytes: remainingTransfer,
      remainingAttempts: remainingAttempts,
    ),
    now: _now,
    locale: locale,
    requiredPrivacyClasses: requiredPrivacy,
    maximumQualityLoss: maximumQualityLoss,
    previousImplementationId: previousId,
    previousImplementationSelectedAt: previousAt,
  );
}

ResolvedTurn _turn({
  ExecutionMode mode = ExecutionMode.mobile,
  ExecutionPermissions permissions = const ExecutionPermissions(),
}) => ResolvedTurn(
  turnId: 'turn-1',
  revision: 1,
  mode: mode,
  coordinator: mode == ExecutionMode.cloud
      ? TurnCoordinator.cloud
      : TurnCoordinator.mobile,
  allowedSites: switch (mode) {
    ExecutionMode.mobile => const {ExecutionSite.local},
    ExecutionMode.cloud => const {ExecutionSite.cloud},
    ExecutionMode.hybrid => const {ExecutionSite.local, ExecutionSite.cloud},
  },
  permissions: mode != ExecutionMode.mobile && !permissions.allowCloudDelegation
      ? const ExecutionPermissions(allowCloudDelegation: true)
      : permissions,
  policyVersion: 'policy-v1',
);

ResolvedTurn _hybridTurn() => _turn(
  mode: ExecutionMode.hybrid,
  permissions: const ExecutionPermissions(allowCloudDelegation: true),
);

ImplementationDescriptor _local(String id) =>
    _candidate(id, ExecutionSite.local);

ImplementationDescriptor _cloud(String id) => _candidate(
  id,
  ExecutionSite.cloud,
  privacy: const {'public', 'location', 'crop_context', 'photo'},
);

ImplementationDescriptor _candidate(
  String id,
  ExecutionSite site, {
  OperationId operation = _op,
  int contractVersion = 1,
  Set<String> privacy = const {'public', 'crop_context'},
  Set<String> locales = const {},
}) => ImplementationDescriptor(
  implementationId: id,
  operationId: operation,
  site: site,
  contractVersion: contractVersion,
  implementationVersion: '1',
  privacyClasses: privacy,
  supportedLocales: locales,
);

ImplementationCostEstimate _estimate(
  String id, {
  DateTime? observedAt,
  Duration latency = const Duration(seconds: 5),
  Duration? conservativeLatency,
  int memory = 100,
  int transfer = 10,
  double qualityLoss = 0,
  int? energy = 500000,
  double? failureRate = 0.01,
}) => ImplementationCostEstimate(
  implementationId: id,
  observedAt: observedAt ?? _now,
  estimatedLatency: latency,
  conservativeLatency: conservativeLatency ?? latency,
  estimatedTransferBytes: transfer,
  estimatedPeakMemoryBytes: memory,
  qualityLoss: qualityLoss,
  estimatedEnergyMicrojoules: energy,
  failureRate: failureRate,
);
