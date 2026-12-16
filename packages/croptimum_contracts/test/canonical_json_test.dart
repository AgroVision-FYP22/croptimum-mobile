import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('canonicalJson', () {
    test('sorts keys at every level and adds no spaces', () {
      final value = {
        'b': [
          true,
          null,
          {'z': -1, 'a': 'x'},
        ],
        'a': 1,
      };

      expect(canonicalJson(value), '{"a":1,"b":[true,null,{"a":"x","z":-1}]}');
    });

    // RFC 8785 section 3.2.3. Code points, so no editor can rewrite them.
    // The RFC's U+FB33 is not NFC, so U+FB00 stands in at the same position.
    test('orders keys by UTF-16 code unit', () {
      const names = {
        0x20ac: 'Euro Sign',
        0x0d: 'Carriage Return',
        0xfb00: 'Latin Small Ligature Ff',
        0x31: 'One',
        0x1f600: 'Emoji: Grinning Face',
        0x80: 'Control',
        0xf6: 'Latin Small Letter O With Diaeresis',
      };
      final input = {
        for (final entry in names.entries)
          String.fromCharCode(entry.key): entry.value,
      };
      final output = jsonDecode(canonicalJson(input)) as Map<String, Object?>;

      expect(output.values, [
        'Carriage Return',
        'One',
        'Control',
        'Latin Small Letter O With Diaeresis',
        'Euro Sign',
        'Emoji: Grinning Face',
        'Latin Small Ligature Ff',
      ]);
    });

    // RFC 8785 section 3.2.2, string member.
    test('escapes strings as the RFC does', () {
      // Euro, $, U+000F, line feed, A, ', B, quote, two backslashes, quote, /
      final input = String.fromCharCodes(const [
        0x20ac, 0x24, 0x0f, 0x0a, 0x41, 0x27, //
        0x42, 0x22, 0x5c, 0x5c, 0x22, 0x2f,
      ]);
      final expected = [
        '"',
        String.fromCharCode(0x20ac),
        r'''$\u000f\nA'B\"\\\\\"/"''',
      ].join();

      expect(canonicalJson(input), expected);
    });

    test('rejects values with no single form', () {
      final bad = <Object?>[
        1.5,
        1.0,
        double.nan,
        9007199254740992,
        String.fromCharCode(0xd800),
        {1: 'a'},
        DateTime.utc(2026),
        Decimal.parse('1'),
      ];
      for (final value in bad) {
        expect(
          () => canonicalJson(value),
          throwsArgumentError,
          reason: '${value.runtimeType} $value',
        );
      }
    });

    test('rejects text that is not NFC, in values and keys', () {
      // One Sinhala syllable, its vowel sign as one code point and as two.
      final composed = String.fromCharCodes(const [0x0d9a, 0x0dda]);
      final decomposed = String.fromCharCodes(const [0x0d9a, 0x0dd9, 0x0dca]);

      expect(() => canonicalJson(decomposed), throwsArgumentError);
      expect(() => canonicalJson({decomposed: 1}), throwsArgumentError);
      expect(() => decodeCanonicalJson('"$decomposed"'), throwsFormatException);
      expect(canonicalSha256(toNfc(decomposed)), canonicalSha256(composed));
    });
  });

  test('toNfc composes Tamil and Sinhala vowel signs', () {
    const pairs = {
      0x0bca: [0x0bc6, 0x0bbe],
      0x0bcb: [0x0bc7, 0x0bbe],
      0x0bcc: [0x0bc6, 0x0bd7],
      0x0dda: [0x0dd9, 0x0dca],
      0x0ddc: [0x0dd9, 0x0dcf],
      0x0ddd: [0x0dd9, 0x0dcf, 0x0dca],
      0x0dde: [0x0dd9, 0x0ddf],
    };
    for (final MapEntry(key: composed, value: parts) in pairs.entries) {
      final apart = String.fromCharCodes(parts);

      expect(toNfc(apart), String.fromCharCode(composed));
      expect(isNfc(apart), isFalse);
      expect(isNfc(toNfc(apart)), isTrue);
    }
    expect(isNfc('rain 12.5 mm'), isTrue);
  });

  test('canonicalSha256 ignores map order', () {
    expect(
      canonicalSha256({}).value,
      '44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a',
    );
    expect(
      canonicalSha256({'a': 1, 'b': 2}),
      canonicalSha256({'b': 2, 'a': 1}),
    );
  });

  group('decodeCanonicalJson', () {
    test('reads canonical text', () {
      expect(decodeCanonicalJson('{"a":[1,"x"]}'), {
        'a': [1, 'x'],
      });
    });

    test('rejects any other text', () {
      const bad = [
        '{"a":1,"a":2}',
        '{"b":1,"a":2}',
        '{ "a":1}',
        '{"a":1.5}',
        '{"a":1} x',
        '```json\n{}\n```',
      ];
      for (final text in bad) {
        expect(
          () => decodeCanonicalJson(text),
          throwsFormatException,
          reason: text,
        );
      }
    });

    test('limits the size in bytes', () {
      expect(
        () => decodeCanonicalJson('"කක"', maxBytes: 7),
        throwsFormatException,
      );
      expect(decodeCanonicalJson('"කක"', maxBytes: 8), isNotNull);
    });
  });
}
