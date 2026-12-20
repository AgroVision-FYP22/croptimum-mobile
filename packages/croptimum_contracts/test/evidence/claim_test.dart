import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('claim');
    expect(wire(sampleClaim().toJson()), json);
    expect(wire(Claim.fromJson(json).toJson()), json);
  });

  test('needs one to eight evidence ids', () {
    for (final count in [0, 9]) {
      final ids = [for (var i = 0; i < count; i++) 'ev-$i'];
      expect(() => sampleClaim(evidenceIds: ids), throwsArgumentError);
      expect(
        () => Claim.fromJson(fixture('claim')..['evidenceIds'] = ids),
        throwsDecodeAt(r'$.evidenceIds'),
      );
    }
  });

  test('rejects over-long text', () {
    expect(
      () => Claim.fromJson(fixture('claim')..['text'] = 'x' * 513),
      throwsDecodeAt(r'$.text'),
    );
    expect(
      () => Claim(id: 'c', text: 'x' * 513, evidenceIds: ['e']),
      throwsArgumentError,
    );
  });

  test('rejects a repeated evidence id', () {
    const ids = ['ev-1', 'ev-1'];
    expect(() => sampleClaim(evidenceIds: ids), throwsArgumentError);
    expect(
      () => Claim.fromJson(fixture('claim')..['evidenceIds'] = ids),
      throwsDecodeAt(r'$.evidenceIds'),
    );
  });
}
