/// The words of the farmer's message a value was read from.
final class SourceSpan {
  const SourceSpan(this.start, this.end, this.text);

  /// The words of [match], which must have been matched against the message
  /// itself so that the offsets point into it.
  SourceSpan.of(Match match) : this(match.start, match.end, match[0]!);

  final int start;
  final int end;
  final String text;

  @override
  String toString() => '"$text"@$start';
}

/// Why a reader gave no value, or how the value it gave was obtained.
enum ReaderNote {
  severalCrops,

  /// The message rules a crop out, or names one only as the crop before.
  cropRuledOut,

  /// A crop the pack does not know, whose name holds one it does, such as
  /// sweet potato.
  otherCrop,

  /// The crop names could not be read from the pack.
  cropNamesUnavailable,
  severalAreas,

  /// A range, a part of a field or a negation, such as "2 to 3 acres".
  areaUnclear,

  /// The size cannot be written exactly in tenths of any unit.
  areaNotExact,

  /// The size is written in a smaller unit, because it is not a whole number
  /// of tenths: a quarter acre is 40 perches.
  areaConverted,
  zoneUnclear,
  waterUnclear,
  croppingUnclear,
  growthHabitUnclear,
  severalDistricts,
  varietyAgeUnclear,

  /// Days were written as the nearest age class of the tables.
  varietyAgeFromDays,
  phOutOfRange,

  /// More than one pH, a range or a negation.
  phUnclear,

  /// More decimals than a soil test value holds.
  phNotExact,
  textureUnclear,
  severalPests,

  /// The message rules a pest out, or tells of one that is gone.
  pestRuledOut,
}

/// What one reader found. There is a [value] only when the message states it,
/// and then [spans] are the words it was read from.
final class InputReading<T extends Object> {
  InputReading.found(
    T this.value,
    List<SourceSpan> spans, [
    Set<ReaderNote> notes = const {},
  ]) : assert(spans.isNotEmpty),
       spans = List.unmodifiable(spans),
       notes = Set.unmodifiable(notes);

  /// No value. [notes] says why when the message had something to read.
  InputReading.none([Set<ReaderNote> notes = const {}])
    : value = null,
      spans = const [],
      notes = Set.unmodifiable(notes);

  final T? value;
  final List<SourceSpan> spans;
  final Set<ReaderNote> notes;

  @override
  String toString() => 'InputReading($value, $spans, $notes)';
}
