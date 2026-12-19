import 'dart:convert';

import 'package:croptimum_local_ai/src/vision/canonical_json.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

// The expected strings and hashes are what `canonical_json` and
// `preprocessing_hash` in ml/disease_classifier/common.py give.
void main() {
  for (final number in [
    '1e-05',
    '1e+16',
    '0.1',
    '1.0',
    '0.0001',
    '0.000123',
    '1000000000000000.0',
    '-0.0',
    '-1.5e-07',
    '123456.789',
    '5e-324',
    '1.7976931348623157e+308',
    '1e+100',
    '0.34912678599357605',
    '-128',
    '10000000000000000',
  ]) {
    test('writes $number as Python does', () {
      expect(canonicalJson(jsonDecode(number)), number);
    });
  }

  test('sorts keys, escapes text and keeps other characters', () {
    final value = {
      'b': [1, 1.0, true, false, null],
      'a': {'z': 1e-05, 'y': 'tab\t "q" \\ é   \x01 \x7f'},
    };

    final text = canonicalJson(value);

    expect(
      text,
      '{"a":{"y":"tab\\t \\"q\\" \\\\ é   \\u0001 \x7f","z":1e-05},'
      '"b":[1,1.0,true,false,null]}',
    );
    expect(
      sha256.convert(utf8.encode(text)).toString(),
      '743a76829ebee84d756d16d627a7b1e3058c860b093c2c513b352ebf8bd4afde',
    );
  });

  test('hashes numbers Dart writes differently as Python does', () {
    final value = {
      'width': 224,
      'scale': 1e-05,
      'mean': [1e16, 0.1, 1.0],
    };

    expect(
      sha256.convert(utf8.encode(canonicalJson(value))).toString(),
      'd7c9dfd0e2b45a9d861a975176398e4d7d7044f65138f944a41513792b732049',
    );
  });
}
