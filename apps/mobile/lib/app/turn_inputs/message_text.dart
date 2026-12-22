// Shared pieces of the message readers. Readers match the message as typed, so
// a match's offsets are the span of the value.

/// A case-insensitive pattern that must stand as whole words.
RegExp wholeWords(String pattern) => RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:$pattern)(?![\\p{L}\\p{M}\\p{N}])',
  caseSensitive: false,
  unicode: true,
);

/// A pattern for the text right before a value. Ends at the value.
RegExp justBefore(String pattern) => RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:$pattern)[\\s-]*\$',
  caseSensitive: false,
  unicode: true,
);

/// A pattern for the text right after a value. Starts at the value's end.
RegExp justAfter(String pattern) => RegExp(
  '^[\\s-]*(?:$pattern)(?![\\p{L}\\p{M}\\p{N}])',
  caseSensitive: false,
  unicode: true,
);

/// The text of [message] before [index], back to the start of its clause.
String clauseBefore(String message, int index) {
  final before = message.substring(0, index);
  final cut = before.lastIndexOf(_clauseEnd);
  return cut < 0 ? before : before.substring(cut + 1);
}

/// The text of [message] from [index] to the end of its clause.
String clauseAfter(String message, int index) {
  final after = message.substring(index);
  final cut = after.indexOf(_clauseEnd);
  return cut < 0 ? after : after.substring(0, cut);
}

// A full stop or comma inside a number does not end a clause.
final _clauseEnd = RegExp(r'[?!;:\n]|[.,](?!\d)');

/// The last [count] words before [index] in its clause, in lower case.
List<String> wordsBefore(String message, int index, {int count = 3}) {
  final words = [
    for (final match in _word.allMatches(
      clauseBefore(message, index).toLowerCase().replaceAll('’', "'"),
    ))
      match[0]!,
  ];
  return words.length <= count ? words : words.sublist(words.length - count);
}

final _word = RegExp(r"[\p{L}\p{M}\p{N}']+", unicode: true);

/// Whether one of the three words before [index] is a negation.
bool negatedBefore(String message, int index) => wordsBefore(
  message,
  index,
).any((word) => _negations.contains(word) || word.endsWith("n't"));

const _negations = {
  'no',
  'not',
  'nor',
  'never',
  'without',
  'cannot',
  'dont',
  'cant',
  'isnt',
  'arent',
};

/// A number as farmers write one: `2`, `2.5`, `1,000`, `1/2`, `3 1/2`, `3½`,
/// `one`, `two and a half`.
const numberPattern =
    '(?:\\d{1,3}(?:,\\d{3})+'
    '|\\d{1,3}\\s*[½¼¾]|[½¼¾]'
    '|\\d{1,3}(?:\\s+|-)[1-3]/[2-4]'
    '|\\d{1,2}/\\d{1,2}'
    '|(?:\\d{1,3}|$_smallNumbers)\\s+and\\s+(?:a\\s+)?half'
    '|\\d{1,6}(?:\\.\\d{1,3})?'
    '|$_smallNumbers)';

const _smallNumbers = '(?:one|two|three|four|five|six|seven|eight|nine|ten)';

/// Text before a number that makes it part of a longer number, a range or a
/// choice: "2 to", "twenty", "3 or", "1.". In "5.2, 2 acres" the comma ends one.
final partOfLongerNumber = RegExp(
  r'(?:\d|[½¼¾]|(?<![\p{L}])(?:one|two|three|four|five|six|seven|eight|nine|ten'
  r'|eleven|twelve|(?:thir|four|fif|six|seven|eigh|nine)teen|twenty|thirty'
  r'|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|point|half))'
  r'(?:[.,]|\s*(?:[-–—/x×~]|(?:to|or|and|by)(?=\s))?\s*)$',
  caseSensitive: false,
  unicode: true,
);

/// An exact fraction, so that no reader rounds without saying so.
typedef Fraction = ({int top, int bottom});

/// Reads text matched by [numberPattern]. Null when it is not a quantity,
/// such as `3/0`.
Fraction? parseNumber(String text) {
  final number = text.toLowerCase().trim();
  final half = RegExp(r'^(\S+)\s+and\s+(?:a\s+)?half$').firstMatch(number);
  if (half != null) {
    final whole = _whole(half[1]!);
    return whole == null ? null : (top: whole * 2 + 1, bottom: 2);
  }
  final sign = RegExp(r'^(\d*)\s*([½¼¾])$').firstMatch(number);
  if (sign != null) {
    final part = switch (sign[2]) {
      '½' => (top: 1, bottom: 2),
      '¼' => (top: 1, bottom: 4),
      _ => (top: 3, bottom: 4),
    };
    final whole = int.tryParse(sign[1]!) ?? 0;
    return (top: whole * part.bottom + part.top, bottom: part.bottom);
  }
  final mixed = RegExp(r'^(?:(\d+)[\s-]+)?(\d+)/(\d+)$').firstMatch(number);
  if (mixed != null) {
    final bottom = int.parse(mixed[3]!);
    if (bottom == 0) return null;
    final whole = int.tryParse(mixed[1] ?? '') ?? 0;
    return (top: whole * bottom + int.parse(mixed[2]!), bottom: bottom);
  }
  final decimal = RegExp(r'^(\d+)\.(\d+)$').firstMatch(number);
  if (decimal != null) {
    var bottom = 1;
    for (var i = 0; i < decimal[2]!.length; i++) {
      bottom *= 10;
    }
    return (
      top: int.parse(decimal[1]!) * bottom + int.parse(decimal[2]!),
      bottom: bottom,
    );
  }
  final whole = _whole(number.replaceAll(',', ''));
  return whole == null ? null : (top: whole, bottom: 1);
}

/// [value] times [factor] as a whole number, or null when it is not one.
int? exactTimes(Fraction value, int factor) {
  final top = value.top * factor;
  return top % value.bottom == 0 ? top ~/ value.bottom : null;
}

int? _whole(String text) =>
    int.tryParse(text) ??
    const {
      'one': 1,
      'two': 2,
      'three': 3,
      'four': 4,
      'five': 5,
      'six': 6,
      'seven': 7,
      'eight': 8,
      'nine': 9,
      'ten': 10,
    }[text];
