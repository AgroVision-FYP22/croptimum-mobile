import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

void main() {
  test('execution modes decode each wire name', () {
    for (final mode in ExecutionMode.values) {
      expect(ExecutionMode.fromWire(mode.wireName, r'$.m'), mode);
    }
    expect(ExecutionMode.values.map((v) => v.wireName), [
      'mobile',
      'cloud',
      'hybrid',
    ]);
  });

  test('execution modes reject an unknown wire name', () {
    expect(
      () => ExecutionMode.fromWire('auto', r'$.mode'),
      throwsDecodeAt(r'$.mode'),
    );
  });

  test('mode preferences decode each wire name, auto included', () {
    for (final preference in ModePreference.values) {
      expect(ModePreference.fromWire(preference.wireName, r'$.p'), preference);
    }
    expect(ModePreference.values.map((v) => v.wireName), [
      'mobile',
      'hybrid',
      'cloud',
      'auto',
    ]);
    expect(
      () => ModePreference.fromWire('edge', r'$.preference'),
      throwsDecodeAt(r'$.preference'),
    );
  });
}
