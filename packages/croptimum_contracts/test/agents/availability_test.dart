import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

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
}
