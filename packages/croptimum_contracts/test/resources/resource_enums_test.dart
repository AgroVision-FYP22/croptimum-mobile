import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

void main() {
  test('thermal levels decode and keep severity order', () {
    expect(ThermalLevel.values.map((v) => v.wireName), [
      'none',
      'light',
      'moderate',
      'severe',
      'critical',
      'emergency',
      'shutdown',
    ]);
    for (final level in ThermalLevel.values) {
      expect(ThermalLevel.fromWire(level.wireName, r'$.t'), level);
    }
    expect(ThermalLevel.moderate.atLeast(ThermalLevel.severe), isFalse);
    expect(ThermalLevel.severe.atLeast(ThermalLevel.severe), isTrue);
    expect(ThermalLevel.shutdown.atLeast(ThermalLevel.severe), isTrue);
  });

  test('link states decode', () {
    expect(LinkState.values.map((v) => v.wireName), [
      'up',
      'degraded',
      'down',
      'recovering',
    ]);
    for (final state in LinkState.values) {
      expect(LinkState.fromWire(state.wireName, r'$.l'), state);
    }
  });

  test('reject an unknown wire name with the path', () {
    expect(
      () => ThermalLevel.fromWire('Severe', r'$.thermal'),
      throwsDecodeAt(r'$.thermal'),
    );
    expect(
      () => LinkState.fromWire('offline', r'$.link'),
      throwsDecodeAt(r'$.link'),
    );
  });
}
