import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../../support/matchers.dart';

void main() {
  test('names the gates, sections, aspects and missing inputs', () {
    expect(DiseaseGate.values.map((v) => v.wireName), [
      'accepted',
      'uncertain',
      'out_of_scope',
    ]);
    expect(GuidanceSection.values.map((v) => v.wireName), [
      'symptoms',
      'cause',
      'conditions',
      'prevention',
      'cultural_control',
      'resistant_varieties',
    ]);
    expect(LookupAspect.values.map((v) => v.wireName), [
      'symptoms',
      'cause',
      'control',
      'prevention',
      'all',
    ]);
    expect(NeedsInput.values.map((v) => v.wireName), ['photo', 'crop']);
  });

  test('decodes every wire name', () {
    for (final gate in DiseaseGate.values) {
      expect(DiseaseGate.fromWire(gate.wireName, r'$'), gate);
    }
    for (final section in GuidanceSection.values) {
      expect(GuidanceSection.fromWire(section.wireName, r'$'), section);
    }
    for (final aspect in LookupAspect.values) {
      expect(LookupAspect.fromWire(aspect.wireName, r'$'), aspect);
    }
    for (final needs in NeedsInput.values) {
      expect(NeedsInput.fromWire(needs.wireName, r'$'), needs);
    }
  });

  test('rejects unknown wire names', () {
    expect(
      () => DiseaseGate.fromWire('outOfScope', r'$'),
      throwsDecodeAt(r'$'),
    );
    expect(() => LookupAspect.fromWire('dose', r'$'), throwsDecodeAt(r'$'));
    expect(() => NeedsInput.fromWire('text', r'$'), throwsDecodeAt(r'$'));
  });

  test('has no section for chemical control', () {
    expect(
      () => GuidanceSection.fromWire('chemical_control', r'$'),
      throwsDecodeAt(r'$'),
    );
  });
}
