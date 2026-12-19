import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

const _golden = <String, Object?>{
  'acceptMin': 0.7,
  'marginMin': 0.2,
  'rejectBelow': 0.4,
  'calibrated': false,
};

void main() {
  test('the placeholder encodes to the golden JSON', () {
    expect(DiseaseGateConfig.placeholder.toJson(), _golden);
  });

  test('decodes the golden JSON and encodes it again unchanged', () {
    final config = DiseaseGateConfig.fromJson(_golden);
    expect(config.acceptMin, 0.7);
    expect(config.marginMin, 0.2);
    expect(config.rejectBelow, 0.4);
    expect(config.calibrated, isFalse);
    expect(config.toJson(), _golden);
  });

  test('accepts whole numbers for the thresholds', () {
    final config = DiseaseGateConfig.fromJson({
      ..._golden,
      'acceptMin': 1,
      'rejectBelow': 0,
    });
    expect(config.acceptMin, 1.0);
    expect(config.rejectBelow, 0.0);
  });

  group('rejects', () {
    void rejects(String name, Object? json, String path) {
      test(name, () {
        expect(
          () => DiseaseGateConfig.fromJson(json),
          throwsA(isA<DecodeException>().having((e) => e.path, 'path', path)),
        );
      });
    }

    rejects('something that is not an object', 'x', r'$');
    for (final key in _golden.keys) {
      rejects('a missing $key', {..._golden}..remove(key), r'$.' + key);
    }
    rejects('an unknown field', {..._golden, 'extra': 1}, r'$.extra');
    rejects('a null value', {..._golden, 'acceptMin': null}, r'$.acceptMin');
    rejects('a string threshold', {
      ..._golden,
      'acceptMin': '0.7',
    }, r'$.acceptMin');
    rejects('a number for calibrated', {
      ..._golden,
      'calibrated': 1,
    }, r'$.calibrated');
    rejects('a threshold above 1', {
      ..._golden,
      'acceptMin': 1.5,
    }, r'$.acceptMin');
    rejects('a negative threshold', {
      ..._golden,
      'marginMin': -0.1,
    }, r'$.marginMin');
    rejects('NaN', {..._golden, 'marginMin': double.nan}, r'$.marginMin');
    rejects('infinity', {
      ..._golden,
      'rejectBelow': double.infinity,
    }, r'$.rejectBelow');
    rejects('rejectBelow above acceptMin', {
      ..._golden,
      'rejectBelow': 0.8,
    }, r'$.rejectBelow');
  });

  group('the constructor', () {
    test('rejects a value outside 0..1', () {
      expect(
        () => DiseaseGateConfig(
          acceptMin: 1.1,
          marginMin: 0.2,
          rejectBelow: 0.4,
          calibrated: false,
        ),
        throwsArgumentError,
      );
    });

    test('rejects rejectBelow above acceptMin', () {
      expect(
        () => DiseaseGateConfig(
          acceptMin: 0.5,
          marginMin: 0.2,
          rejectBelow: 0.6,
          calibrated: false,
        ),
        throwsArgumentError,
      );
    });

    test('accepts rejectBelow equal to acceptMin', () {
      final config = DiseaseGateConfig(
        acceptMin: 0.5,
        marginMin: 0.2,
        rejectBelow: 0.5,
        calibrated: true,
      );
      expect(config.calibrated, isTrue);
    });
  });
}
