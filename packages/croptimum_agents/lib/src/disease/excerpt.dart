/// Longest excerpt, matching the limit on claim text and evidence extracts.
const int maxExcerptLength = 512;

const String _ellipsis = '…';

/// Shortens [text] to at most [maxLength] UTF-16 units.
///
/// Surrounding whitespace is dropped. Text that is too long is cut at the last
/// sentence end or line break that fits and ends with `…`; a single long
/// sentence is cut where the limit falls, never inside a surrogate pair. The
/// `…` counts toward [maxLength].
String excerpt(String text, {int maxLength = maxExcerptLength}) {
  if (maxLength < 2) throw ArgumentError('maxLength must be at least 2');
  final trimmed = text.trim();
  if (trimmed.length <= maxLength) return trimmed;

  var windowEnd = maxLength - _ellipsis.length;
  if (_isHighSurrogate(trimmed.codeUnitAt(windowEnd - 1))) windowEnd -= 1;

  final cut = _lastBoundary(trimmed, windowEnd) ?? windowEnd;
  return '${trimmed.substring(0, cut).trimRight()}$_ellipsis';
}

/// The end of the last sentence or line inside `text[0, windowEnd)`, or null.
///
/// A sentence ends at `.`, `!` or `?` followed by whitespace; the character
/// after the window may supply that whitespace. A line ends before a line feed.
int? _lastBoundary(String text, int windowEnd) {
  for (var i = windowEnd - 1; i > 0; i--) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x0A || unit == 0x0D) return i;
    if (_isSentenceEnd(unit) && _isWhitespace(text.codeUnitAt(i + 1))) {
      return i + 1;
    }
  }
  return null;
}

bool _isSentenceEnd(int unit) =>
    unit == 0x2E || unit == 0x21 || unit == 0x3F; // . ! ?

bool _isWhitespace(int unit) => String.fromCharCode(unit).trim().isEmpty;

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
