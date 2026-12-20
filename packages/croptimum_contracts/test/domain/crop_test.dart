import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

void main() {
  test('round trips the three crops by wire name', () {
    expect(Crop.values.map((v) => v.wireName), [
      'tomato',
      'potato',
      'capsicum',
    ]);
    for (final crop in Crop.values) {
      expect(Crop.fromWire(crop.wireName, r'$'), crop);
    }
  });

  test('rejects an unknown crop', () {
    expect(() => Crop.fromWire('rice', r'$.crop'), throwsDecodeAt(r'$.crop'));
  });
}
