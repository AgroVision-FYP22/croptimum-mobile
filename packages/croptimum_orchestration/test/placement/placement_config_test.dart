import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../support/placement_samples.dart';

Map<String, Object?> _obj(Object? value) => value as Map<String, Object?>;

PlacementConfig _decoded(void Function(Map<String, Object?> json) change) {
  final json = placementConfigJson();
  change(json);
  return PlacementConfig.fromJson(json);
}

void main() {
  group('PlacementConfig', () {
    test('loads the committed file', () {
      final config = loadPlacementConfig();
      expect(config.configVersion, 1);
      expect(config.maxTasks, 8);
      expect(config.searchTimeLimitMs, 50);
      expect(config.gatewayConfigured, isFalse);
      expect(config.batteryCritical, 0.1);
      expect(config.thermalGate, ThermalLevel.severe);
      expect(config.memoryMargin, 0.2);
      expect(config.rttLimitMs, 1500);
      expect(config.failureLimit, 0.3);
      expect(config.coverageMin, 0.8);
      expect(config.staticLowBatteryLevel, 0.2);
    });

    test('holds the criticalities of methodology B6', () {
      final config = loadPlacementConfig();
      double criticality(String op) => config.operation(op).criticality;
      expect(criticality('synthesis.compose'), 1.0);
      expect(criticality('judge.evaluate'), 1.0);
      expect(criticality('disease.identify'), 0.9);
      expect(criticality('disease.lookup'), 0.9);
      expect(criticality('pest.identify'), 0.9);
      expect(criticality('weather.forecast'), 0.6);
      expect(criticality('soil.profile'), 0.6);
      expect(criticality('history.read'), 0.3);
    });

    test('weather has a freshness limit and the others have none', () {
      final config = loadPlacementConfig();
      final freshness = config.operation('weather.forecast').freshness!;
      expect(freshness.maxAge, const Duration(hours: 6));
      expect(freshness.cachedAllowedWithFlag, isTrue);
      expect(config.operation('disease.identify').freshness, isNull);
    });

    test('an operation missing from the file is an error, not a default', () {
      expect(
        () => loadPlacementConfig().operation('crop.rotate'),
        throwsArgumentError,
      );
    });

    test('parse rejects text that is not JSON', () {
      expect(() => PlacementConfig.parse('{'), throwsA(isA<DecodeException>()));
    });

    group('rejects', () {
      void rejects(
        String name,
        void Function(Map<String, Object?> json) change,
        String path,
      ) {
        test(name, () {
          expect(
            () => _decoded(change),
            throwsA(isA<DecodeException>().having((e) => e.path, 'path', path)),
          );
        });
      }

      rejects('an unknown root key', (j) => j['extra'] = 1, r'$.extra');
      rejects(
        'an unknown limit',
        (j) => _obj(j['limits'])['extra'] = 1,
        r'$.limits.extra',
      );
      rejects(
        'an unknown operation key',
        (j) => _obj(_obj(j['operations'])['disease.lookup'])['extra'] = 1,
        r'$.operations.disease.lookup.extra',
      );
      rejects(
        'an unknown freshness key',
        (j) => _obj(
          _obj(_obj(j['operations'])['weather.forecast'])['freshness'],
        )['extra'] = 1,
        r'$.operations.weather.forecast.freshness.extra',
      );
      rejects('a missing field', (j) => j.remove('maxTasks'), r'$.maxTasks');
      rejects(
        'a missing limit',
        (j) => _obj(j['limits']).remove('memoryMargin'),
        r'$.limits.memoryMargin',
      );
      rejects(
        'a missing operation field',
        (j) =>
            _obj(_obj(j['operations'])['disease.lookup']).remove('criticality'),
        r'$.operations.disease.lookup.criticality',
      );
      rejects(
        'a wrong version',
        (j) => j['configVersion'] = 2,
        r'$.configVersion',
      );
      rejects('a text task limit', (j) => j['maxTasks'] = '8', r'$.maxTasks');
      rejects(
        'a fractional task limit',
        (j) => j['maxTasks'] = 8.5,
        r'$.maxTasks',
      );
      rejects('too many tasks', (j) => j['maxTasks'] = 11, r'$.maxTasks');
      rejects('zero tasks', (j) => j['maxTasks'] = 0, r'$.maxTasks');
      rejects(
        'a text flag',
        (j) => j['gatewayConfigured'] = 'false',
        r'$.gatewayConfigured',
      );
      rejects(
        'a null value',
        (j) => j['gatewayConfigured'] = null,
        r'$.gatewayConfigured',
      );
      rejects(
        'a battery level above 1',
        (j) => _obj(j['limits'])['batteryCritical'] = 1.5,
        r'$.limits.batteryCritical',
      );
      rejects(
        'a non-finite limit',
        (j) => _obj(j['limits'])['rttLimitMs'] = double.infinity,
        r'$.limits.rttLimitMs',
      );
      rejects(
        'an unknown thermal level',
        (j) => _obj(j['limits'])['thermalGate'] = 'lava',
        r'$.limits.thermalGate',
      );
      rejects(
        'a bad operation name',
        (j) => _obj(j['operations'])['Disease'] = _obj(
          _obj(j['operations'])['disease.lookup'],
        ),
        r'$.operations.Disease',
      );
      rejects(
        'a criticality above 1',
        (j) => _obj(_obj(j['operations'])['disease.lookup'])['criticality'] = 2,
        r'$.operations.disease.lookup.criticality',
      );
      rejects(
        'an unknown sensitive input',
        (j) =>
            _obj(_obj(j['operations'])['disease.lookup'])['sensitiveInputs'] = [
              'face',
            ],
        r'$.operations.disease.lookup.sensitiveInputs[0]',
      );
      rejects(
        'a repeated sensitive input',
        (j) =>
            _obj(_obj(j['operations'])['disease.lookup'])['sensitiveInputs'] = [
              'photo',
              'photo',
            ],
        r'$.operations.disease.lookup.sensitiveInputs',
      );
      rejects(
        'a zero freshness limit',
        (j) => _obj(
          _obj(_obj(j['operations'])['weather.forecast'])['freshness'],
        )['maxAgeHours'] = 0,
        r'$.operations.weather.forecast.freshness.maxAgeHours',
      );
    });

    group('modeConfig', () {
      test(
        'reproduces the M10 limits, except that it is the file that sets them',
        () {
          final derived = loadPlacementConfig().modeConfig;
          final defaults = ModeConfig();
          expect(derived.batteryCritical, defaults.batteryCritical);
          expect(derived.thermalGate, defaults.thermalGate);
          expect(derived.memoryMargin, defaults.memoryMargin);
          expect(derived.rttLimitMs, defaults.rttLimitMs);
          expect(derived.failureLimit, defaults.failureLimit);
          expect(derived.coverageMin, defaults.coverageMin);
          expect(derived.gatewayConfigured, defaults.gatewayConfigured);
          expect(derived.datedLiveDataOps, defaults.datedLiveDataOps);
          // soil.profile takes a point, so the file lists it; M10's default
          // only knew weather.forecast.
          expect(derived.locationOps, {
            ...defaults.locationOps,
            'soil.profile',
          });
        },
      );

      test('the dated and location sets follow the file', () {
        final config = _decoded((j) {
          final ops = _obj(j['operations']);
          _obj(
            _obj(ops['weather.forecast'])['freshness'],
          )['cachedAllowedWithFlag'] = false;
          _obj(ops['soil.profile'])['sensitiveInputs'] = ['location'];
          _obj(ops['disease.identify'])['sensitiveInputs'] = [
            'photo',
            'location',
          ];
        });
        expect(config.modeConfig.datedLiveDataOps, isEmpty);
        expect(config.modeConfig.locationOps, {
          'weather.forecast',
          'soil.profile',
          'disease.identify',
        });
      });

      test('the profile builder and the resolver use one source', () {
        // Turning cached weather off in the file removes the cached-data
        // allowance from the profile, which in turn makes Mobile infeasible.
        final registry = placementRegistry([
          impl('weather.forecast', ExecutionSite.local),
        ]);
        PlacementConfig configWith(bool cachedAllowed) => _decoded((j) {
          _obj(
            _obj(_obj(j['operations'])['weather.forecast'])['freshness'],
          )['cachedAllowedWithFlag'] = cachedAllowed;
        });
        RequestProfile profileFor(PlacementConfig config) =>
            RequestProfileBuilder(
              registry: registry,
              config: config.modeConfig,
            ).build(
              RequestFacts(
                hasImage: false,
                text: 'will it rain tomorrow',
                hasPoint: true,
              ),
              PlanningCapability(fastPathEligible: true, slmInstalled: false),
            );
        ModeDecision decide(PlacementConfig config) =>
            ExecutionModeResolver(config.modeConfig).resolve(
              profileFor(config),
              UserExecutionSettings(),
              healthySnapshot(),
              planning: PlanningCapability(
                fastPathEligible: true,
                slmInstalled: false,
              ),
            );

        final allowed = decide(configWith(true));
        expect(allowed.mode, ExecutionMode.mobile);
        expect(allowed.capabilityWarnings, ['cached_data.weather.forecast']);

        final forbidden = decide(configWith(false));
        expect(forbidden.mode, isNull);
        expect(
          forbidden.reasonCodes,
          contains(ReasonCodes.liveDataUnavailable),
        );
      });
    });
  });
}
