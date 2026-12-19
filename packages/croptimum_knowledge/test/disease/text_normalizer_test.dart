import 'dart:convert';
import 'dart:io';

import 'package:croptimum_knowledge/src/disease/text_normalizer.dart';
import 'package:test/test.dart';

void main() {
  test('matches the vectors the Python build is tested with', () {
    final vectors = jsonDecode(
      File(
        '../../knowledge_packs/tools/tests/fixtures/'
        'alias_norm_vectors.json',
      ).readAsStringSync(),
    ) as List<Object?>;

    expect(vectors, isNotEmpty);
    for (final vector in vectors.cast<Map<String, Object?>>()) {
      final input = vector['input'] as String;
      expect(normalizeName(input), vector['expected'], reason: input);
    }
  });

  test('composes characters to NFC', () {
    expect(normalizeName('Cafe\u0301'), 'caf\u00e9');
  });

  test('collapses the spaces Python knows and Dart trim does not', () {
    expect(normalizeName('\u001clate\u001f\u0085blight\u3000'), 'late blight');
  });

  test('keeps U+FEFF, which Python does not treat as space', () {
    expect(normalizeName('\ufefflate'), '\ufefflate');
  });

  test('gives an empty string for blank text', () {
    expect(normalizeName(' \t\n '), isEmpty);
  });
}
