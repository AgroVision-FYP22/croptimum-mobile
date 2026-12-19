import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../support/placement_samples.dart';

PlacementConfig _config({bool gateway = false, bool cachedAllowed = true}) {
  final json = placementConfigJson();
  json['gatewayConfigured'] = gateway;
  final ops = json['operations'] as Map<String, Object?>;
  final weather = ops['weather.forecast'] as Map<String, Object?>;
  (weather['freshness'] as Map<String, Object?>)['cachedAllowedWithFlag'] =
      cachedAllowed;
  return PlacementConfig.fromJson(json);
}

/// Runs the gates for [candidate] as the only option of one task running [op].
GateRejection? _gate(
  ImplementationOption candidate, {
  String op = 'disease.lookup',
  PlacementSnapshot? snapshot,
  ExecutionMode mode = ExecutionMode.hybrid,
  Budgets? budgets,
  SharingPolicy? sharing,
  Map<String, Duration> evidenceAge = const {},
  PlacementConfig? config,
}) {
  final context = contextOf(
    graph: graphOf({'t1': op}),
    options: {
      't1': [candidate],
    },
    snapshot: snapshot,
    mode: mode,
    budgets: budgets,
    sharing:
        sharing ??
        const SharingPolicy(
          allowPhotoUpload: true,
          allowLocation: true,
          allowHistory: true,
        ),
    evidenceAge: evidenceAge,
  );
  return Gates.firstRejection(candidate, context, config ?? _config());
}

Matcher _rejectedBy(GateCode code, [String? detail]) => isA<GateRejection>()
    .having((r) => r.gate, 'gate', code)
    .having((r) => r.detail, 'detail', detail ?? isNotEmpty);

void main() {
  group('mode_forbids', () {
    test('rejects a cloud option in a Mobile turn, even with a gateway', () {
      final cloud = option(site: ExecutionSite.cloud);
      expect(
        _gate(
          cloud,
          mode: ExecutionMode.mobile,
          config: _config(gateway: true),
        ),
        _rejectedBy(GateCode.modeForbids),
      );
      expect(
        _gate(
          cloud,
          mode: ExecutionMode.hybrid,
          config: _config(gateway: true),
        ),
        isNull,
      );
    });

    test('never rejects a local option', () {
      expect(_gate(option(), mode: ExecutionMode.mobile), isNull);
    });
  });

  group('readiness', () {
    test('passes a ready option', () {
      expect(Gates.readiness(option()), isNull);
    });

    test('not_ready carries the registry reason', () {
      expect(
        Gates.readiness(option(ready: false, reason: 'warming_up')),
        _rejectedBy(GateCode.notReady, 'warming_up'),
      );
    });

    test('a local option names a missing model or pack', () {
      expect(
        Gates.readiness(option(ready: false, reason: Gates.reasonModelMissing)),
        _rejectedBy(GateCode.modelMissing),
      );
      expect(
        Gates.readiness(option(ready: false, reason: Gates.reasonPackMissing)),
        _rejectedBy(GateCode.packMissing),
      );
    });

    test('a cloud option with those reasons is only not_ready', () {
      expect(
        Gates.readiness(
          option(
            site: ExecutionSite.cloud,
            ready: false,
            reason: Gates.reasonModelMissing,
          ),
        ),
        _rejectedBy(GateCode.notReady, 'model_missing'),
      );
    });
  });

  group('memory', () {
    // A peak of 1000 bytes with a 20% margin needs 1200 bytes free.
    ImplementationOption withPeak(ExecutionLane lane, [int? peak = 1000]) =>
        option(
          lane: lane,
          estimate: OptionEstimate(peakMemoryBytes: peak),
        );

    for (final (available, passes) in [
      (1200, true),
      (1199, false),
      (5000, true),
    ]) {
      test(
        '$available bytes free for a 1000 byte peak ${passes ? 'passes' : 'fails'}',
        () {
          final rejection = _gate(
            withPeak(ExecutionLane.vision),
            snapshot: healthySnapshot(memory: available),
          );
          expect(rejection, passes ? isNull : _rejectedBy(GateCode.memory));
        },
      );
    }

    test('a light lane is checked too when the peak is known', () {
      expect(
        _gate(
          withPeak(ExecutionLane.deterministic),
          snapshot: healthySnapshot(memory: 1199),
        ),
        _rejectedBy(GateCode.memory),
      );
    });

    test('unknown free memory rejects a model lane and not a light one', () {
      for (final lane in [ExecutionLane.slm, ExecutionLane.vision]) {
        expect(
          _gate(withPeak(lane), snapshot: healthySnapshot(memory: null)),
          _rejectedBy(GateCode.memory, Gates.unknownReading),
          reason: lane.wireName,
        );
      }
      expect(
        _gate(
          withPeak(ExecutionLane.deterministic),
          snapshot: healthySnapshot(memory: null),
        ),
        isNull,
      );
    });

    test('an unknown peak does not reject when free memory is known', () {
      expect(_gate(withPeak(ExecutionLane.vision, null)), isNull);
    });
  });

  group('thermal', () {
    final cases = <(ThermalLevel?, ExecutionLane, bool)>[
      (ThermalLevel.moderate, ExecutionLane.vision, true),
      (ThermalLevel.severe, ExecutionLane.vision, false),
      (ThermalLevel.critical, ExecutionLane.slm, false),
      (ThermalLevel.moderate, ExecutionLane.slm, true),
      (ThermalLevel.shutdown, ExecutionLane.deterministic, true),
      (null, ExecutionLane.vision, false),
      (null, ExecutionLane.deterministic, true),
    ];
    for (final (level, lane, passes) in cases) {
      test(
        '${level?.wireName ?? 'unknown'} on ${lane.wireName} ${passes ? 'passes' : 'fails'}',
        () {
          final rejection = _gate(
            option(lane: lane),
            snapshot: healthySnapshot(thermal: level),
          );
          expect(rejection, passes ? isNull : _rejectedBy(GateCode.thermal));
        },
      );
    }
  });

  group('battery_critical', () {
    final cases = <(double?, bool?, bool)>[
      (0.11, false, true),
      (0.11, null, true),
      (0.10, false, false),
      (0.05, false, false),
      (0.05, true, true),
      (0.10, null, false),
      (null, false, false),
      (null, null, false),
      (null, true, true),
    ];
    for (final (battery, charging, passes) in cases) {
      test(
        'battery $battery, charging $charging ${passes ? 'passes' : 'fails'}',
        () {
          final rejection = _gate(
            option(),
            snapshot: healthySnapshot(battery: battery, charging: charging),
          );
          expect(
            rejection,
            passes ? isNull : _rejectedBy(GateCode.batteryCritical),
          );
        },
      );
    }
  });

  group('stale_evidence', () {
    const op = 'weather.forecast';
    final strict = _config(cachedAllowed: false);
    final limit = const Duration(hours: 6);

    test('evidence at the limit is fresh, one second over is stale', () {
      expect(
        _gate(option(), op: op, evidenceAge: {'t1': limit}, config: strict),
        isNull,
      );
      expect(
        _gate(
          option(),
          op: op,
          evidenceAge: {'t1': limit + const Duration(seconds: 1)},
          config: strict,
        ),
        _rejectedBy(GateCode.staleEvidence, 'older_than_limit'),
      );
    });

    test('flagged cached data may be stale when the operation allows it', () {
      expect(
        _gate(option(), op: op, evidenceAge: {'t1': const Duration(days: 3)}),
        isNull,
      );
    });

    test('an unknown evidence age is stale unless cached data is allowed', () {
      expect(
        _gate(option(), op: op, config: strict),
        _rejectedBy(GateCode.staleEvidence, Gates.unknownReading),
      );
      expect(_gate(option(), op: op, config: _config()), isNull);
    });

    test(
      'cached evidence is a concession only when it is not known to be fresh',
      () {
        final cached = _config();
        final context = contextOf(
          graph: graphOf({'t1': op}),
          options: {
            't1': [option()],
          },
          evidenceAge: const {},
        );
        bool uses(
          Map<String, Duration> age, {
          ImplementationOption? candidate,
          PlacementConfig? config,
        }) {
          final c = contextOf(
            graph: context.graph,
            options: context.options,
            evidenceAge: age,
          );
          return Gates.usesCachedEvidence(
            candidate ?? option(),
            c,
            config ?? cached,
          );
        }

        expect(uses({}), isTrue, reason: 'unknown age');
        expect(
          uses({'t1': const Duration(days: 3)}),
          isTrue,
          reason: 'older than the limit',
        );
        expect(uses({'t1': limit}), isFalse, reason: 'at the limit is fresh');
        expect(uses({'t1': Duration.zero}), isFalse);
        expect(
          uses({}, config: strict),
          isFalse,
          reason: 'not allowed, so a rejection instead',
        );
        expect(
          uses({}, candidate: option(site: ExecutionSite.cloud)),
          isFalse,
          reason: 'a cloud option has fresh data',
        );
      },
    );

    test('an operation with no freshness limit needs no evidence age', () {
      expect(_gate(option(), op: 'disease.lookup'), isNull);
    });

    test('does not apply to a cloud option', () {
      expect(
        _gate(
          option(site: ExecutionSite.cloud),
          op: op,
          config: _config(gateway: true),
        ),
        isNull,
      );
    });
  });

  group('cloud gates', () {
    ImplementationOption cloud({
      OptionEstimate? estimate,
      Set<SensitiveData> data = const {},
    }) => option(
      site: ExecutionSite.cloud,
      estimate: estimate,
      sensitiveData: data,
    );
    final withGateway = _config(gateway: true);

    test('gateway_not_configured when the file says so', () {
      expect(_gate(cloud()), _rejectedBy(GateCode.gatewayNotConfigured));
      expect(_gate(cloud(), config: withGateway), isNull);
    });

    test('an unusable link is link_down', () {
      for (final link in [LinkState.down, LinkState.recovering, null]) {
        expect(
          _gate(
            cloud(),
            snapshot: healthySnapshot(link: link),
            config: withGateway,
          ),
          _rejectedBy(GateCode.linkDown),
          reason: '$link',
        );
      }
    });

    for (final (rtt, passes) in [
      (1500.0, true),
      (1501.0, false),
      (null, false),
    ]) {
      test('round trip $rtt ms ${passes ? 'passes' : 'fails'}', () {
        expect(
          _gate(
            cloud(),
            snapshot: healthySnapshot(rtt: rtt),
            config: withGateway,
          ),
          passes ? isNull : _rejectedBy(GateCode.linkSlow),
        );
      });
    }

    for (final (rate, passes) in [(0.30, true), (0.31, false), (null, false)]) {
      test('failure rate $rate ${passes ? 'passes' : 'fails'}', () {
        expect(
          _gate(
            cloud(),
            snapshot: healthySnapshot(failure: rate),
            config: withGateway,
          ),
          passes ? isNull : _rejectedBy(GateCode.linkUnreliable),
        );
      });
    }

    group('a degraded link', () {
      final degraded = healthySnapshot(link: LinkState.degraded);
      GateRejection? run(int? p90, Budgets budgets) => _gate(
        cloud(estimate: OptionEstimate(p90LatencyMs: p90)),
        snapshot: degraded,
        budgets: budgets,
        config: withGateway,
      );

      test('passes only if the p90 latency fits the time left', () {
        expect(run(5000, Budgets(deadlineMs: 20000, elapsedMs: 15000)), isNull);
        expect(
          run(5001, Budgets(deadlineMs: 20000, elapsedMs: 15000)),
          _rejectedBy(GateCode.linkSlow, 'degraded_deadline'),
        );
      });

      group('also obeys the round-trip and failure-rate limits', () {
        final fits = Budgets(deadlineMs: 20000, elapsedMs: 1000);
        GateRejection? withReadings({
          Object? rtt = 100.0,
          Object? failure = 0.01,
        }) => _gate(
          cloud(estimate: OptionEstimate(p90LatencyMs: 100)),
          snapshot: healthySnapshot(
            link: LinkState.degraded,
            rtt: rtt,
            failure: failure,
          ),
          budgets: fits,
          config: withGateway,
        );

        test(
          'a failure rate of 0.9 is link_unreliable even if the deadline fits',
          () {
            expect(
              withReadings(failure: 0.9),
              _rejectedBy(GateCode.linkUnreliable, 'above_limit'),
            );
          },
        );

        test('the limits are the same as on an up link', () {
          expect(withReadings(rtt: 1500.0), isNull);
          expect(
            withReadings(rtt: 1501.0),
            _rejectedBy(GateCode.linkSlow, 'above_limit'),
          );
          expect(withReadings(failure: 0.30), isNull);
          expect(
            withReadings(failure: 0.31),
            _rejectedBy(GateCode.linkUnreliable),
          );
        });

        test('unknown readings do not pass', () {
          expect(
            withReadings(rtt: null),
            _rejectedBy(GateCode.linkSlow, Gates.unknownReading),
          );
          expect(
            withReadings(failure: null),
            _rejectedBy(GateCode.linkUnreliable, Gates.unknownReading),
          );
        });

        test(
          'a slow link fails on its round trip before its deadline is checked',
          () {
            expect(
              _gate(
                cloud(estimate: OptionEstimate(p90LatencyMs: 99999)),
                snapshot: healthySnapshot(
                  link: LinkState.degraded,
                  rtt: 2000.0,
                ),
                budgets: fits,
                config: withGateway,
              ),
              _rejectedBy(GateCode.linkSlow, 'above_limit'),
            );
          },
        );
      });

      test('cannot be verified without a deadline or a p90 estimate', () {
        expect(
          run(100, Budgets()),
          _rejectedBy(GateCode.linkSlow, 'degraded_unverified'),
        );
        expect(
          run(null, Budgets(deadlineMs: 20000)),
          _rejectedBy(GateCode.linkSlow, 'degraded_unverified'),
        );
      });
    });

    group('privacy', () {
      for (final data in SensitiveData.values) {
        test('${data.wireName} is rejected only if the policy forbids it', () {
          const allowAll = SharingPolicy(
            allowPhotoUpload: true,
            allowLocation: true,
            allowHistory: true,
          );
          final forbidding = switch (data) {
            SensitiveData.photo => const SharingPolicy(
              allowLocation: true,
              allowHistory: true,
            ),
            SensitiveData.location => const SharingPolicy(
              allowPhotoUpload: true,
              allowHistory: true,
            ),
            SensitiveData.history => const SharingPolicy(
              allowPhotoUpload: true,
              allowLocation: true,
            ),
          };
          expect(
            _gate(
              cloud(data: {data}),
              sharing: forbidding,
              config: withGateway,
            ),
            _rejectedBy(GateCode.privacy, data.wireName),
          );
          expect(
            _gate(
              cloud(data: {data}),
              sharing: allowAll,
              config: withGateway,
            ),
            isNull,
          );
        });
      }

      test('an option that sends nothing sensitive passes a policy that shares nothing', () {
        expect(
          _gate(cloud(), sharing: const SharingPolicy(), config: withGateway),
          isNull,
        );
      });
    });
  });

  group('order', () {
    test('mode_forbids comes before not_ready', () {
      expect(
        _gate(
          option(site: ExecutionSite.cloud, ready: false),
          mode: ExecutionMode.mobile,
        ),
        _rejectedBy(GateCode.modeForbids),
      );
    });

    test('not_ready comes before the resource gates', () {
      expect(
        _gate(
          option(ready: false, lane: ExecutionLane.vision),
          snapshot: healthySnapshot(thermal: ThermalLevel.critical),
        ),
        _rejectedBy(GateCode.notReady),
      );
    });

    test('memory comes before thermal, thermal before battery', () {
      final vision = option(
        lane: ExecutionLane.vision,
        estimate: OptionEstimate(peakMemoryBytes: 1000),
      );
      final all = healthySnapshot(
        memory: 10,
        thermal: ThermalLevel.critical,
        battery: 0.01,
      );
      expect(_gate(vision, snapshot: all), _rejectedBy(GateCode.memory));
      expect(
        _gate(
          vision,
          snapshot: healthySnapshot(
            thermal: ThermalLevel.critical,
            battery: 0.01,
          ),
        ),
        _rejectedBy(GateCode.thermal),
      );
      expect(
        _gate(vision, snapshot: healthySnapshot(battery: 0.01)),
        _rejectedBy(GateCode.batteryCritical),
      );
    });

    test('the gateway comes before the link, the link before privacy', () {
      final sensitive = option(
        site: ExecutionSite.cloud,
        sensitiveData: {SensitiveData.photo},
      );
      const nothing = SharingPolicy();
      final down = healthySnapshot(link: LinkState.down);
      expect(
        _gate(sensitive, snapshot: down, sharing: nothing),
        _rejectedBy(GateCode.gatewayNotConfigured),
      );
      final withGateway = _config(gateway: true);
      expect(
        _gate(sensitive, snapshot: down, sharing: nothing, config: withGateway),
        _rejectedBy(GateCode.linkDown),
      );
      expect(
        _gate(sensitive, sharing: nothing, config: withGateway),
        _rejectedBy(GateCode.privacy),
      );
    });
  });
}
