/// Why a direct answer may not be shown, or null when it may.
///
/// The answer is the model's own reasoning, so it cannot be compared word for
/// word with the facts. These rules catch what must never come from a model:
///
/// - a number that neither the facts nor the question holds;
/// - an amount, even a correct one: amounts are read in the facts below it;
/// - a product or a pesticide by name or kind;
/// - a month, or a cause such as soil or insects, that neither of them holds;
/// - a promise, or a doubt in the facts that became a certainty;
/// - an answer that is too long, cut off, or in another script.
///
/// They do not notice a wrong reason or two facts that swapped places. That is
/// left to the semantic Judge.
AnswerFault? answerFault({
  required String question,
  required String facts,
  required String answer,
  List<String> doseLines = const [],
}) {
  final text = answer.trim();
  if (text.isEmpty) return AnswerFault.empty;
  if (text.length > maxDirectAnswerLength ||
      _sentenceEnd.allMatches(text).length > maxDirectAnswerSentences ||
      text.contains('\n')) {
    return AnswerFault.tooLong;
  }
  if (!_ended.hasMatch(text)) return AnswerFault.cutOff;
  if (_foreign.hasMatch(text)) return AnswerFault.otherScript;
  final known = _numbers('$question\n$facts');
  if (!known.containsAll(_numbers(text))) return AnswerFault.newNumber;
  if (_amount.hasMatch(text)) return AnswerFault.amount;
  if (_pesticide.hasMatch(text) || _namesProduct(text, doseLines)) {
    return AnswerFault.product;
  }
  if (_promise.hasMatch(text)) return AnswerFault.promise;
  final given = '$question\n$facts';
  if (answerTopics.any((t) => t.hasMatch(text) && !t.hasMatch(given))) {
    return AnswerFault.newTopic;
  }
  return null;
}

enum AnswerFault {
  empty,
  tooLong,
  cutOff,
  otherScript,
  newNumber,
  amount,
  product,
  promise,
  newTopic,
}

/// Limits of a direct answer: it opens the checked facts, it does not replace
/// them.
const maxDirectAnswerLength = 420;
const maxDirectAnswerSentences = 3;

final _sentenceEnd = RegExp(r'[.!?](?=\s|$)');
final _ended = RegExp(r'[.!?]["”)]?$');
final _foreign = RegExp(r'[^\u0000-\u024F\u2000-\u206F\u20A0-\u20CF°−]');
final _amount = RegExp(
  r'\d\s*(?:g|kg|mg|ml|l|lit(?:re|er)s?|grams?|tsp|tbsp|spoons?|ppm|%\s*(?:wp|ec|'
  r'sc|wg|sl))\b',
  caseSensitive: false,
);

/// Common endings of active ingredients, and the kinds of product.
final _pesticide = RegExp(
  r'\b(?:\w+(?:zeb|nil|azole|strobin|carb|phos|thrin|pyr|cloprid|mycin|oxanil|'
  r'laxyl)|copper|sulphur|sulfur|captan|thiram|abamectin|carbofuran)\b',
  caseSensitive: false,
);

/// Things a small model likes to blame. Each entry holds the words that count as
/// the same thing, so "insects" is supported by facts about whiteflies.
final answerTopics = [
  for (final words in const [
    'soils?|ground|field soil',
    'roots?',
    'insects?|(?:white ?)?fl(?:y|ies)|thrips|aphids?|vectors?|mites?|beetles?|'
        '(?:leaf ?|plant ?)?hoppers?|mealy ?bugs?|bugs?',
    'winds?|windy|airborne|air',
    'rain\\w*|wet\\w*|moist\\w*|humid\\w*|water\\w*|drain\\w*|damp\\w*',
    'hot|heat|cold|cool|warm\\w*|temperatures?|°C',
    'fertili[sz]ers?|nitrogen|manure|compost',
    'seeds?|seedlings?|tubers?',
    'tools?|equipment|knives|knife',
    'animals?|birds?|humans?|people|children',
    'money|pay|paid|price|cost|earn\\w*|income|profit',
    'january|february|march|april|may (?:is|to|and)|june|july|august|'
        'september|october|november|december',
  ])
    RegExp('\\b(?:$words)\\b', caseSensitive: false),
];
final _promise = RegExp(
  r'\b(?:guarantee\w*|certainly|definitely|for sure|100\s*%|always works?|'
  r'completely safe|no risk|cures?)\b',
  caseSensitive: false,
);

/// A date is one value, so that `2026-01-09` does not allow "9 years".
final _value = RegExp(r'\d{4}-\d{2}-\d{2}|\d+(?:\.\d+)?');

Set<Object> _numbers(String text) => {
  for (final match in _value.allMatches(text))
    double.tryParse(match[0]!) ?? match[0]!,
};

/// Whether [text] names a product of [lines]: the word before a strength, as in
/// "Mancozeb 64% + Metalaxyl 8% WP", or a line that opens with one word only.
bool _namesProduct(String text, List<String> lines) => lines
    .expand((line) => _productName.allMatches(line))
    .map((match) => match[1] ?? match[2]!)
    .any(
      (name) => RegExp(
        '\\b${RegExp.escape(name)}\\b',
        caseSensitive: false,
      ).hasMatch(text),
    );

final _productName = RegExp(
  r'([A-Za-z][A-Za-z-]{3,})\*?(?:\s*\([^)]*\))?\*?\s+\d+(?:\.\d+)?\s*(?:%|g/[lI])|'
  r'^([A-Za-z-]{5,})[:.]',
);
