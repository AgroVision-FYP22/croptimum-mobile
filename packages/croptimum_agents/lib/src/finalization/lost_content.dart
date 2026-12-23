/// Whether [answer], a rewording of [checked], leaves out or changes something.
///
/// The template text was already checked against the evidence, so a rewording is
/// only useful when it still says all of it. Plain comparisons decide:
///
/// - both texts hold the same numbers, so no amount, date or range is dropped
///   or invented;
/// - every sentence of [checked] shares at least half of its words with
///   [answer], and at least half of the words that no other sentence has, so a
///   warning is not dropped because a similar one is still there;
/// - every source line and every list of amounts, such as `Urea 75, TSP 200`,
///   is in [answer] word for word and in the same order;
/// - a sentence that was cut off with `…` is still cut off;
/// - both texts deny equally often and use the same words of direction, such as
///   `below` or `acidic`.
///
/// This is deliberately strict: a wrong alarm only costs the smoother wording.
/// It does not notice two single numbers that swapped places, or a list of
/// amounts given to another stage; that is left to the semantic Judge.
bool losesContent(String checked, String answer) {
  final before = _numbers(checked);
  final after = _numbers(answer);
  if (before.length != after.length || !before.containsAll(after)) return true;

  final said = _words(answer);
  final sentences = [
    for (final sentence in checked.split(_sentenceEnd))
      if (_words(sentence) case final words when words.isNotEmpty) words,
  ];
  final uses = <String, int>{};
  for (final word in sentences.expand((words) => words)) {
    uses[word] = (uses[word] ?? 0) + 1;
  }
  bool mostlySaid(Set<String> words) =>
      words.where(said.contains).length * 2 >= words.length;
  for (final words in sentences) {
    final own = {
      for (final word in words)
        if (uses[word] == 1) word,
    };
    if (!mostlySaid(words) || !mostlySaid(own)) return true;
  }

  final plain = _plain(answer);
  for (final pattern in [_source, _amounts]) {
    var from = 0;
    for (final match in pattern.allMatches(checked)) {
      final text = _plain(match[0]!);
      from = plain.indexOf(text, from);
      if (from < 0) return true;
      from += text.length;
    }
  }
  return _count(_cutOff, checked) != _count(_cutOff, answer) ||
      _count(_denial, checked) != _count(_denial, answer) ||
      _directions(checked).length != _directions(answer).length ||
      !_directions(checked).containsAll(_directions(answer));
}

/// Whether [answer] uses a word of substance that [checked] does not hold.
///
/// Words are compared by their first five letters, so `forecasts` matches
/// `forecast`. Only [_connecting] words may be new. English only: words in
/// other scripts are not judged.
bool addsContent(String checked, String answer) {
  final known = {for (final word in _latin(checked)) _stem(word)};
  return _latin(
    answer,
  ).any((word) => !known.contains(_stem(word)) && !_connecting.contains(word));
}

/// A source line up to its closing date or version.
final _source = RegExp(r'^Source: .*(?:\)|version [^\s]+)', multiLine: true);

/// Two or more named amounts after a colon, or the field totals of the same.
final _amounts = RegExp(
  r'(?<=: )(?:[A-Za-z]+ ){1,3}\d[\d.]*\*?(?:, (?:[A-Za-z]+ ){1,3}\d[\d.]*\*?)+'
  r'|about \d[\d.]*(?:, \d[\d.]*)+',
);
final _cutOff = RegExp(r'…|\.\.\.');
final _denial = RegExp(
  r"\b(?:not|no|nor|never|cannot|without|nothing)\b|n't\b",
  caseSensitive: false,
);
final _direction = RegExp(
  r'\b(?:below|above|within|beyond|under|over|low|high|less|more|minimum|'
  r'maximum|before|after|acidic|alkaline|neutral|rainfed|irrigated)\b',
  caseSensitive: false,
);

int _count(RegExp pattern, String text) => pattern.allMatches(text).length;

Set<String> _directions(String text) => {
  for (final match in _direction.allMatches(text)) match[0]!.toLowerCase(),
};

String _plain(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

Iterable<String> _latin(String text) =>
    RegExp(r'[a-z]{4,}')
        .allMatches(text.toLowerCase())
        .map((match) => match[0]!);

String _stem(String word) => word.length > 5 ? word.substring(0, 5) : word;

/// Words that join or address, and carry no farming content of their own.
const _connecting = {
  'about', 'also', 'around', 'based', 'been', 'being', 'both', 'comes', //
  'each', 'expect', 'expected', 'following', 'found', 'from', 'gives',
  'have',
  'here',
  'into',
  'just',
  'keep',
  'likely',
  'mind',
  'need',
  'needed',
  'needs',
  'amounts',
  'only', 'please', 'remember', 'says', 'shown', 'shows', 'since', 'some',
  'such', 'than', 'that', 'their', 'them', 'then', 'there', 'these', 'they',
  'this', 'those', 'using', 'very', 'were', 'what', 'when', 'where',
  'which', 'while', 'will', 'with', 'would', 'your', 'yours',
};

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
