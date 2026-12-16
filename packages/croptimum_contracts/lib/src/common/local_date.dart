/// A calendar day with no time of day, written `2026-12-17`.
///
/// It has no time zone of its own. Whatever holds it must say whose calendar it
/// is, as `Forecast.zone` does.
final class LocalDate implements Comparable<LocalDate> {
  const LocalDate._(this._text);

  /// Throws [FormatException] for another spelling or an impossible date.
  factory LocalDate.parse(String text) {
    if (_syntax.hasMatch(text)) {
      final day = DateTime.parse('${text}T00:00:00.000Z');
      // DateTime.parse rolls 30 February over into March.
      if (day.toIso8601String().startsWith(text)) return LocalDate._(text);
    }
    throw FormatException('Not a date as YYYY-MM-DD', text);
  }

  static final _syntax = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

  final String _text;

  @override
  int compareTo(LocalDate other) => _text.compareTo(other._text);

  @override
  bool operator ==(Object other) => other is LocalDate && other._text == _text;

  @override
  int get hashCode => _text.hashCode;

  @override
  String toString() => _text;
}
