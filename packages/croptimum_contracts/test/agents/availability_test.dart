import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

Availability build({DateTime? observedAt}) => Availability(
  implId: 'disease-identify-local',
  generation: 0,
  ready: true,
  observedAt: observedAt ?? DateTime.utc(2026, 12, 14, 10),
);

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('availability');
    final availability = Availability(
      implId: 'disease-identify-local',
      generation: 3,
      ready: false,
      reason: 'model_missing',
      observedAt: DateTime.utc(2026, 12, 14, 10),
    );
    expect(wire(availability.toJson()), json);
    expect(wire(Availability.fromJson(json).toJson()), json);
  });

  test('rejects a negative generation', () {
    expect(
      () => Availability.fromJson(fixture('availability')..['generation'] = -1),
      throwsDecodeAt(r'$.generation'),
    );
    expect(
      () => Availability(
        implId: 'i',
        generation: -1,
        ready: true,
        observedAt: DateTime.utc(2026),
      ),
      throwsArgumentError,
    );
  });

  test('omits an absent reason and decodes without one', () {
    final json = wire(build().toJson());
    expect(json.keys, isNot(contains('reason')));
    final decoded = Availability.fromJson(json);
    expect(decoded.reason, isNull);
    expect(wire(decoded.toJson()), json);
  });

  test('rejects an observedAt that is not UTC', () {
    expect(
      () => build(observedAt: DateTime(2026, 12, 14)),
      throwsArgumentError,
    );
    final json = fixture('availability')
      ..['observedAt'] = '2026-12-14T15:30:00.000+05:30';
    expect(() => Availability.fromJson(json), throwsDecodeAt(r'$.observedAt'));
  });

  test('round trips observedAt at both ends of the year range', () {
    for (final time in boundaryTimestamps) {
      final json = wire(build(observedAt: time).toJson());
      expect(wire(Availability.fromJson(json).toJson()), json);
    }
  });

  test('rejects an observedAt outside the years 0000 to 9999', () {
    for (final time in outOfRangeTimestamps) {
      expect(() => build(observedAt: time), throwsArgumentError);
    }
  });
}
