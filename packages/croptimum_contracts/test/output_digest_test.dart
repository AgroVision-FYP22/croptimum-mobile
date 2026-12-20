import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  // Expected digests were produced by Python:
  // json.dumps(v, sort_keys=True, separators=(',', ':'), ensure_ascii=False).
  final sinhala = String.fromCharCodes(const [
    0x0DAD,
    0x0D9A,
    0x0DCA,
    0x0D9A,
    0x0DCF,
    0x0DBD,
    0x0DD2,
  ]);

  group('canonicalDigest', () {
    test('matches an independent implementation', () {
      expect(
        canonicalDigest(<String, Object?>{}),
        '44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a',
      );
      expect(
        canonicalDigest({
          'b': [true, null, 'x', -3],
          'a': 1,
          'c': {'z': 0, 'y': 'q"\\'},
        }),
        '822b4b6f76a02a0eb6349293460bde5c7e2ecb7699a122274e6287f44b13ddc1',
      );
      expect(
        canonicalDigest({'crop': sinhala, 'n': 125}),
        '5d7af45f0307affe6f526e5e3838977c972abaef532385e5219b6d6a7c04eabb',
      );
    });

    test('does not depend on key order', () {
      expect(
        canonicalDigest({'a': 1, 'b': 2}),
        canonicalDigest({'b': 2, 'a': 1}),
      );
    });

    test('changes when any value changes', () {
      expect(canonicalDigest({'a': 1}), isNot(canonicalDigest({'a': 2})));
      expect(canonicalDigest({'a': 1}), isNot(canonicalDigest({'b': 1})));
    });
  });

  group('canonicalJson', () {
    test('sorts keys at every level and adds no spaces', () {
      expect(
        canonicalJson({
          'b': [
            {'z': 1, 'a': 2},
          ],
          'a': null,
        }),
        '{"a":null,"b":[{"a":2,"z":1}]}',
      );
    });

    test('refuses values with more than one spelling or none', () {
      final bad = <Object?>[
        1.5,
        1.0,
        double.nan,
        9007199254740992,
        String.fromCharCode(0xd800),
        {1: 'a'},
        DateTime.utc(2026),
      ];
      for (final value in bad) {
        expect(
          () => canonicalJson(value),
          throwsArgumentError,
          reason: '$value',
        );
      }
    });
  });

  test('bytesDigest hashes raw bytes', () {
    expect(
      bytesDigest(const [97, 98, 99]),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });
}
