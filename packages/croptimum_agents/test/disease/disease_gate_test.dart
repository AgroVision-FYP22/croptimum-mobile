import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

/// Values that are exact in binary, so a boundary test is not at the mercy of
/// rounding: 0.75 - 0.5 is exactly the margin 0.25.
final _config = DiseaseGateConfig(
  acceptMin: 0.75,
  marginMin: 0.25,
  rejectBelow: 0.5,
  calibrated: false,
);

void main() {
  DiseaseGate gate(
    List<double> scores, [
    ImageQuality quality = ImageQuality.ok,
    DiseaseGateConfig? config,
  ]) => gateFor(scores, quality, config ?? _config);

  group('the top score', () {
    const cases = <(String, List<double>, DiseaseGate)>[
      ('just below rejectBelow', [0.4999, 0.0], DiseaseGate.outOfScope),
      ('exactly rejectBelow', [0.5, 0.0], DiseaseGate.uncertain),
      ('between rejectBelow and acceptMin', [0.74, 0.0], DiseaseGate.uncertain),
      ('exactly acceptMin', [0.75, 0.0], DiseaseGate.accepted),
      ('above acceptMin', [0.9, 0.0], DiseaseGate.accepted),
    ];
    for (final (name, scores, expected) in cases) {
      test('$name is ${expected.wireName}', () {
        expect(gate(scores), expected);
      });
    }
  });

  group('the margin over the second score', () {
    const cases = <(String, List<double>, DiseaseGate)>[
      ('just below marginMin', [0.8, 0.5501], DiseaseGate.uncertain),
      ('exactly marginMin', [0.75, 0.5], DiseaseGate.accepted),
      ('above marginMin', [0.875, 0.125], DiseaseGate.accepted),
      ('no lead at all', [0.5, 0.5], DiseaseGate.uncertain),
    ];
    for (final (name, scores, expected) in cases) {
      test('$name is ${expected.wireName}', () {
        expect(gate(scores), expected);
      });
    }

    test('a third score does not matter', () {
      expect(gate([0.875, 0.125, 0.125]), DiseaseGate.accepted);
    });
  });

  group('a single label', () {
    test('counts the second score as 0', () {
      expect(gate([0.75]), DiseaseGate.accepted);
    });

    test('is still rejected below rejectBelow', () {
      expect(gate([0.25]), DiseaseGate.outOfScope);
    });

    test('is uncertain between the thresholds', () {
      expect(gate([0.625]), DiseaseGate.uncertain);
    });
  });

  group('image quality', () {
    test('degraded caps an otherwise accepted answer at uncertain', () {
      expect(gate([0.9, 0.0], ImageQuality.degraded), DiseaseGate.uncertain);
    });

    test('degraded still reaches out_of_scope on a low score', () {
      expect(gate([0.25, 0.0], ImageQuality.degraded), DiseaseGate.outOfScope);
    });

    test('degraded keeps a middling answer uncertain', () {
      expect(gate([0.625, 0.0], ImageQuality.degraded), DiseaseGate.uncertain);
    });

    test('rejected is out of scope whatever the scores', () {
      expect(gate([0.99, 0.0], ImageQuality.rejected), DiseaseGate.outOfScope);
    });
  });

  group('a different config', () {
    test('uses its own thresholds', () {
      final strict = DiseaseGateConfig(
        acceptMin: 0.9,
        marginMin: 0.5,
        rejectBelow: 0.75,
        calibrated: true,
      );
      expect(
        gate([0.875, 0.0], ImageQuality.ok, strict),
        DiseaseGate.uncertain,
      );
      expect(gate([0.5, 0.0], ImageQuality.ok, strict), DiseaseGate.outOfScope);
      expect(gate([0.95, 0.25], ImageQuality.ok, strict), DiseaseGate.accepted);
    });

    test('the placeholder values match the plan', () {
      final placeholder = DiseaseGateConfig.placeholder;
      expect(placeholder.acceptMin, 0.70);
      expect(placeholder.marginMin, 0.20);
      expect(placeholder.rejectBelow, 0.40);
      expect(placeholder.calibrated, isFalse);
    });
  });

  group('input the caller must get right', () {
    test('no scores is an error', () {
      expect(() => gate([]), throwsArgumentError);
    });

    test('scores not sorted highest first is an error', () {
      expect(() => gate([0.25, 0.75]), throwsArgumentError);
    });
  });
}
