import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

PlacementSnapshot build({DateTime? takenAt}) =>
    PlacementSnapshot(takenAt: takenAt ?? DateTime.utc(2026, 12, 14, 10));

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('placement_snapshot');
    final snapshot = PlacementSnapshot(
      takenAt: DateTime.utc(2026, 12, 14, 10),
      batteryLevel: 0.42,
      charging: false,
      batterySaver: true,
      thermal: ThermalLevel.moderate,
      thermalHeadroom: 0.8,
      availableMemoryBytes: 1500000000,
      lowMemory: false,
      link: LinkState.degraded,
      metered: true,
      rttMsEwma: 320.5,
      failureRateEwma: 0.05,
      upKbpsEstimate: 900,
      downKbpsEstimate: 4200,
    );
    expect(wire(snapshot.toJson()), json);
    expect(wire(PlacementSnapshot.fromJson(json).toJson()), json);
  });

  test('only takenAt is required; unknown values are omitted', () {
    final json = wire(build().toJson());
    expect(json.keys, ['takenAt']);
    final decoded = PlacementSnapshot.fromJson(json);
    expect(decoded.batteryLevel, isNull);
    expect(decoded.thermal, isNull);
    expect(decoded.link, isNull);
    expect(wire(decoded.toJson()), json);
    expect(
      () => PlacementSnapshot.fromJson(<String, Object?>{}),
      throwsDecodeAt(r'$.takenAt'),
    );
  });

  test('rejects an unknown field', () {
    expect(
      () => PlacementSnapshot.fromJson(
        fixture('placement_snapshot')..['gps'] = 1,
      ),
      throwsDecodeAt(r'$.gps'),
    );
  });

  test('rejects an explicit null for each optional field', () {
    final json = fixture('placement_snapshot');
    for (final key in json.keys.where((k) => k != 'takenAt')) {
      expect(
        () => PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..[key] = null,
        ),
        throwsDecodeAt('\$.$key'),
        reason: key,
      );
    }
  });

  test('rejects values out of range', () {
    const bad = <String, Object?>{
      'batteryLevel': 1.1,
      'failureRateEwma': -0.1,
      'thermalHeadroom': -1,
      'availableMemoryBytes': -1,
      'rttMsEwma': -5,
      'upKbpsEstimate': -1,
      'downKbpsEstimate': -1,
    };
    for (final MapEntry(:key, :value) in bad.entries) {
      expect(
        () => PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..[key] = value,
        ),
        throwsDecodeAt('\$.$key'),
        reason: key,
      );
    }
  });

  test('constructors reject the same ranges and non-finite numbers', () {
    final takenAt = DateTime.utc(2026);
    final builders = <String, PlacementSnapshot Function()>{
      'battery high': () =>
          PlacementSnapshot(takenAt: takenAt, batteryLevel: 1.1),
      'battery NaN': () =>
          PlacementSnapshot(takenAt: takenAt, batteryLevel: double.nan),
      'failure rate low': () =>
          PlacementSnapshot(takenAt: takenAt, failureRateEwma: -0.1),
      'headroom negative': () =>
          PlacementSnapshot(takenAt: takenAt, thermalHeadroom: -1),
      'memory negative': () =>
          PlacementSnapshot(takenAt: takenAt, availableMemoryBytes: -1),
      'rtt infinite': () =>
          PlacementSnapshot(takenAt: takenAt, rttMsEwma: double.infinity),
      'up negative': () =>
          PlacementSnapshot(takenAt: takenAt, upKbpsEstimate: -1),
      'down NaN': () =>
          PlacementSnapshot(takenAt: takenAt, downKbpsEstimate: double.nan),
    };
    for (final MapEntry(:key, value: build) in builders.entries) {
      expect(build, throwsArgumentError, reason: key);
    }
  });

  test('accepts the limits of each range', () {
    final low = PlacementSnapshot(
      takenAt: DateTime.utc(2026),
      batteryLevel: 0,
      failureRateEwma: 0,
      availableMemoryBytes: 0,
    );
    final high = PlacementSnapshot(
      takenAt: DateTime.utc(2026),
      batteryLevel: 1,
      failureRateEwma: 1,
    );
    expect(low.batteryLevel, 0);
    expect(high.failureRateEwma, 1);
  });

  test(
    'rejects wrong types, unknown enum values and whole-number doubles ok',
    () {
      expect(
        () => PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..['charging'] = 'yes',
        ),
        throwsDecodeAt(r'$.charging'),
      );
      expect(
        () => PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..['availableMemoryBytes'] = 1.5,
        ),
        throwsDecodeAt(r'$.availableMemoryBytes'),
      );
      expect(
        () => PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..['thermal'] = 'hot',
        ),
        throwsDecodeAt(r'$.thermal'),
      );
      expect(
        () => PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..['link'] = 'offline',
        ),
        throwsDecodeAt(r'$.link'),
      );
      expect(
        PlacementSnapshot.fromJson(
          fixture('placement_snapshot')..['batteryLevel'] = 1,
        ).batteryLevel,
        1.0,
      );
    },
  );

  test('rejects a takenAt that is not UTC', () {
    expect(() => build(takenAt: DateTime(2026, 12, 14)), throwsArgumentError);
    expect(
      () => PlacementSnapshot.fromJson(
        fixture('placement_snapshot')
          ..['takenAt'] = '2026-12-14T15:30:00.000+05:30',
      ),
      throwsDecodeAt(r'$.takenAt'),
    );
  });

  test('round trips takenAt at both ends of the year range', () {
    for (final time in boundaryTimestamps) {
      final json = wire(build(takenAt: time).toJson());
      expect(wire(PlacementSnapshot.fromJson(json).toJson()), json);
    }
    for (final time in outOfRangeTimestamps) {
      expect(() => build(takenAt: time), throwsArgumentError);
    }
  });
}
