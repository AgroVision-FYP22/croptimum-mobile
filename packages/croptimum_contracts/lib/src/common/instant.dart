/// A moment in UTC, to the millisecond.
///
/// Its only text form is `2026-12-16T08:30:00.000Z`.
final class Instant implements Comparable<Instant> {
  const Instant._(this.epochMs);

  /// Throws [RangeError] outside the years 0000 to 9999.
  factory Instant.fromEpochMs(int epochMs) {
    RangeError.checkValueInInterval(epochMs, _min, _max, 'epochMs');
    return Instant._(epochMs);
  }

  /// Converts to UTC and drops anything finer than a millisecond.
  factory Instant.fromDateTime(DateTime time) =>
      Instant.fromEpochMs(time.millisecondsSinceEpoch);

  /// Reads the standard form only. Throws [FormatException] otherwise,
  /// including for impossible dates such as 30 February.
  factory Instant.parse(String text) {
    if (_syntax.hasMatch(text)) {
      final instant = Instant.fromDateTime(DateTime.parse(text));
      // DateTime.parse rolls 30 February over into March.
      if (instant.toString() == text) return instant;
    }
    throw FormatException('Not a UTC instant with milliseconds', text);
  }

  static final RegExp _syntax = RegExp(
    r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$',
  );
  static final int _min = DateTime.utc(0).millisecondsSinceEpoch;
  static final int _max = DateTime.utc(
    9999,
    12,
    31,
    23,
    59,
    59,
    999,
  ).millisecondsSinceEpoch;

  /// Milliseconds since 1970-01-01T00:00:00Z.
  final int epochMs;

  Instant add(Duration duration) =>
      Instant.fromEpochMs(epochMs + duration.inMilliseconds);

  /// How long this is after [earlier]; negative if it is before it.
  Duration difference(Instant earlier) =>
      Duration(milliseconds: epochMs - earlier.epochMs);

  bool isBefore(Instant other) => epochMs < other.epochMs;

  bool isAfter(Instant other) => epochMs > other.epochMs;

  @override
  int compareTo(Instant other) => epochMs.compareTo(other.epochMs);

  @override
  bool operator ==(Object other) =>
      other is Instant && other.epochMs == epochMs;

  @override
  int get hashCode => epochMs.hashCode;

  @override
  String toString() => DateTime.fromMillisecondsSinceEpoch(
    epochMs,
    isUtc: true,
  ).toIso8601String();
}
