import 'package:croptimum_knowledge/src/disease/fts_query.dart';
import 'package:test/test.dart';

void main() {
  test('quotes each word and requires all of them', () {
    expect(buildMatchQuery('late blight'), '"late" AND "blight"');
  });

  test('doubles quotes inside a word', () {
    expect(buildMatchQuery('a"b'), '"a""b"');
  });

  test('keeps operators and symbols inside quotes', () {
    expect(buildMatchQuery('near or blight*'), '"near" AND "or" AND "blight*"');
  });

  test('leaves out words of punctuation alone', () {
    expect(buildMatchQuery('late - * blight'), '"late" AND "blight"');
  });

  test('removes NUL', () {
    expect(buildMatchQuery('la\u0000te'), '"late"');
  });

  test('gives null when there is no word', () {
    for (final name in ['', '***', '" - "', '\u0000']) {
      expect(buildMatchQuery(name), isNull, reason: name);
    }
  });
}
