import 'package:croptimum_agents/src/disease/excerpt.dart';
import 'package:test/test.dart';

void main() {
  test('leaves short text unchanged apart from trimming', () {
    expect(
      excerpt('  Brown spots on old leaves.  \n'),
      'Brown spots on old leaves.',
    );
  });

  test('keeps text of exactly the maximum length', () {
    final text = 'a' * maxExcerptLength;
    expect(excerpt(text), text);
  });

  test('cuts text one unit over the limit and marks the cut', () {
    final result = excerpt('a' * (maxExcerptLength + 1));
    expect(result.length, maxExcerptLength);
    expect(result, endsWith('…'));
  });

  test('cuts at the last sentence end that fits', () {
    final first = '${'a' * 300}.';
    final second = '${'b' * 150}.';
    final third = 'c' * 200;
    final result = excerpt('$first $second $third');
    expect(result, '$first $second…');
    expect(result.length, lessThanOrEqualTo(maxExcerptLength));
  });

  test('treats a question mark and an exclamation mark as sentence ends', () {
    final result = excerpt('${'a' * 100}? ${'b' * 100}! ${'c' * 600}');
    expect(result, '${'a' * 100}? ${'b' * 100}!…');
  });

  test('does not end a sentence at a full stop inside a number', () {
    final text = 'Spray at 2.5 times ${'x' * 600}';
    final result = excerpt(text);
    expect(result.length, maxExcerptLength);
    expect(result, startsWith('Spray at 2.5 times x'));
  });

  test('cuts at a line break when no sentence end is later', () {
    final result = excerpt('${'a' * 200}\n${'b' * 200}\n${'c' * 400}');
    expect(result, '${'a' * 200}\n${'b' * 200}…');
  });

  test('uses the sentence end when it is later than the line break', () {
    final result = excerpt('${'a' * 100}\n${'b' * 100}. ${'c' * 600}');
    expect(result, '${'a' * 100}\n${'b' * 100}.…');
  });

  test('cuts one long sentence where the limit falls', () {
    final result = excerpt('a' * 2000);
    expect(result, '${'a' * (maxExcerptLength - 1)}…');
  });

  test('sees a sentence end whose space lies just past the window', () {
    // The full stop is the last unit of the window; its space is outside it.
    final text = '${'a' * (maxExcerptLength - 2)}. ${'b' * 50}';
    final result = excerpt(text);
    expect(result, '${'a' * (maxExcerptLength - 2)}.…');
    expect(result.length, maxExcerptLength);
  });

  test('never splits a surrogate pair', () {
    // 510 units, then an emoji: its high surrogate would be the 511th unit.
    final text = '${'a' * 510}😀${'b' * 50}';
    final result = excerpt(text);
    expect(result, '${'a' * 510}…');
    expect(result.codeUnits.every((u) => u < 0xD800 || u > 0xDFFF), isTrue);
  });

  test('keeps a whole surrogate pair that fits', () {
    final text = '${'a' * 509}😀${'b' * 50}';
    final result = excerpt(text);
    expect(result, '${'a' * 509}😀…');
    expect(result.length, maxExcerptLength);
  });

  test('honours a smaller limit', () {
    expect(
      excerpt('Short one. Longer second sentence here.', maxLength: 20),
      'Short one.…',
    );
  });

  test('rejects a limit too small to hold a mark', () {
    expect(() => excerpt('abc', maxLength: 1), throwsArgumentError);
  });
}
