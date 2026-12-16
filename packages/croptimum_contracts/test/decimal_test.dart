import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  Decimal d(String text) => Decimal.parse(text);

  group('parse', () {
    test('prints the standard form', () {
      const cases = {
        '0': '0',
        '-0': '0',
        '-0.000': '0',
        '12': '12',
        '100': '100',
        '12.50': '12.5',
        '12.000': '12',
        '0.05': '0.05',
        '-0.5': '-0.5',
        '-12.340': '-12.34',
      };
      cases.forEach((input, expected) {
        expect(d(input).toString(), expected, reason: input);
      });
    });

    test('keeps every digit of a large value', () {
      const text = '123456789012345678.000000000000001';
      expect(d(text).toString(), text);
    });

    test('rejects anything that is not plain notation', () {
      const bad = [
        '',
        '-',
        '+1',
        '01',
        '.5',
        '5.',
        '1e3',
        '1E-05',
        'NaN',
        'Infinity',
        ' 1',
        '1\n',
        '1,5',
        '1.2.3',
        '0x10',
      ];
      for (final text in bad) {
        expect(() => d(text), throwsFormatException, reason: '"$text"');
      }
    });

    test('rejects over-long input', () {
      expect(() => d('1' * (Decimal.maxLength + 1)), throwsFormatException);
    });
  });

  group('fromNum', () {
    String convert(num value, {int scale = 1}) =>
        Decimal.fromNum(value, scale: scale).toString();

    test('removes float noise at the chosen precision', () {
      expect(convert(4.803333333333334), '4.8');
      expect(convert(0.1 + 0.2, scale: 2), '0.3');
    });

    test('handles values that JSON writes with an exponent', () {
      final values = jsonDecode('[1e-05, 1e-07]') as List;
      expect(convert(values[0] as num), '0');
      expect(convert(values[1] as num, scale: 7), '0.0000001');
    });

    test('turns negative zero into zero', () {
      expect(convert(-0.01), '0');
      expect(convert(-0.0), '0');
    });

    test('keeps integers exact', () {
      expect(convert(12), '12');
      expect(convert(9007199254740993), '9007199254740993');
    });

    test('rejects values that are not usable numbers', () {
      for (final value in [double.nan, double.infinity, -double.infinity]) {
        expect(() => convert(value), throwsFormatException, reason: '$value');
      }
      expect(() => convert(1e21), throwsFormatException);
    });

    test('rejects an impossible scale', () {
      expect(() => convert(1.5, scale: -1), throwsRangeError);
      expect(() => convert(1.5, scale: 21), throwsRangeError);
    });
  });

  group('equality and ordering', () {
    test('ignores trailing zeros', () {
      expect(d('12.5'), d('12.50'));
      expect(d('12.5').hashCode, d('12.50').hashCode);
      expect({d('1'), d('1.0'), d('1.00')}, hasLength(1));
    });

    test('tells different values apart', () {
      expect(d('12.5'), isNot(d('1.25')));
      expect(d('5'), isNot(d('-5')));
    });

    test('orders numerically', () {
      final values = ['10', '-2', '0.5', '2', '-2.5', '0.45'].map(d).toList()
        ..sort();
      expect(values.join(' '), '-2.5 -2 0.45 0.5 2 10');
      expect(d('3.10').compareTo(d('3.1')), 0);
    });
  });
}
