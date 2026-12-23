/// Whether [answer], a rewording of [checked], leaves out or changes something.
///
/// The template text was already checked against the evidence, so a rewording is
/// only useful when it still says all of it. Two plain comparisons decide:
///
/// - both texts hold the same numbers, so no amount, date or range is dropped
///   or invented;
/// - every sentence of [checked] shares at least half of its words with
///   [answer], so a warning without a number, or a whole result, is not dropped.
///
/// This is deliberately strict: a wrong alarm only costs the smoother wording.
/// It does not notice two numbers that swapped places, or a sentence that says
/// the opposite in the same words; that is left to the semantic Judge.
bool losesContent(String checked, String answer) {
  final before = _numbers(checked);
  final after = _numbers(answer);
  if (before.length != after.length || !before.containsAll(after)) return true;

  final said = _words(answer);
  return checked.split(_sentenceEnd).any((sentence) {
    final words = _words(sentence);
    return words.isNotEmpty &&
        words.where(said.contains).length * 2 < words.length;
  });
}

/// A new line, or the space after a full stop, question or exclamation mark.
final _sentenceEnd = RegExp(r'\n+|(?<=[.!?…])\s+');

final _number = RegExp(r'\d+(?:\.\d+)?');
final _thousands = RegExp(r'(?<=\d),(?=\d{3}(?!\d))');

/// Letters with their combining marks, which Sinhala and Tamil vowels are.
final _word = RegExp(r'[\p{L}\p{M}]{3,}', unicode: true);

/// By value, so `5` and `5.0`, or `2,400` and `2400`, are the same number.
Set<double> _numbers(String text) => {
  for (final match in _number.allMatches(text.replaceAll(_thousands, '')))
    double.parse(match[0]!),
};

Set<String> _words(String text) => {
  for (final match in _word.allMatches(text.toLowerCase())) match[0]!,
};
