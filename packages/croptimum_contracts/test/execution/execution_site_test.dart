import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

void main() {
  test('decodes each wire name', () {
    for (final site in ExecutionSite.values) {
      expect(ExecutionSite.fromWire(site.wireName, r'$.site'), site);
    }
    expect(ExecutionSite.values.map((s) => s.wireName), ['local', 'cloud']);
  });

  test('rejects an unknown wire name', () {
    expect(
      () => ExecutionSite.fromWire('edge', r'$.site'),
      throwsDecodeAt(r'$.site'),
    );
  });
}
