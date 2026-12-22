import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'input_reading.dart';
import 'message_text.dart';

/// Reads the size of the field: a number and an area unit, such as "2 acres",
/// "half an acre" or "40 perches".
///
/// A rate ("per acre", "50 kg an acre") is not a size. Two sizes, a range, a
/// part of a field or a negation give no value.
InputReading<FieldArea> readArea(String message) {
  final notes = <ReaderNote>{};
  final found = <({FieldArea area, SourceSpan span, bool converted})>[];
  for (final match in _area.allMatches(message)) {
    final before = message.substring(0, match.start);
    final after = message.substring(match.end);
    if (_rate.hasMatch(before)) continue;
    final article = match.namedGroup('article') != null;
    if (article && _amountPer.hasMatch(before)) continue;
    if (partOfLongerNumber.hasMatch(before) ||
        _partOf.hasMatch(before) ||
        _limit.hasMatch(before) ||
        _more.hasMatch(after) ||
        negatedBefore(message, match.start)) {
      notes.add(ReaderNote.areaUnclear);
      continue;
    }
    final size = _size(match);
    final area = size == null || size.top <= 0
        ? null
        : _exact(size, _unit(match.namedGroup('unit')!));
    if (area == null) {
      notes.add(ReaderNote.areaNotExact);
      continue;
    }
    found.add((
      area: area.area,
      span: SourceSpan.of(match),
      converted: area.converted,
    ));
  }
  // Something about a size could not be read, so the rest is not trusted.
  if (notes.isNotEmpty || found.isEmpty) return InputReading.none(notes);
  final first = found.first;
  final same = found.every(
    (other) =>
        (other.area.hectares - first.area.hectares).abs() <
        first.area.hectares * 1e-6,
  );
  if (!same) return InputReading.none({ReaderNote.severalAreas});
  return InputReading.found(
    first.area,
    [for (final entry in found) entry.span],
    {if (first.converted) ReaderNote.areaConverted},
  );
}

final _area = wholeWords(
  '(?:(?<part>half|quarter|three[\\s-]+quarters?)(?:\\s+of)?(?:\\s+an?)?'
  '|(?<article>an?)(?:\\s+(?<articlePart>half|quarter)(?:\\s+of\\s+an?)?)?'
  '|(?<number>$numberPattern))[\\s-]*'
  '(?<unit>acres?|ac|hectares?|ha|perch(?:es)?'
  '|sq(?:uare)?\\.?\\s*m(?:et(?:er|re)s?)?|sqm|m2|m²)',
);

/// "per acre", "for every 1 acre", "kg/1 ha".
final _rate = RegExp(
  r'(?:(?<![\p{L}])(?:per|each|every)|/)\s*$',
  caseSensitive: false,
  unicode: true,
);

/// "50 kg an acre", "how much an acre".
final _amountPer = justBefore(
  '(?:\\d\\s*)?(?:kg|kgs|kilos?|kilograms?|g|grams?|bags?|lit(?:re|er)s?|l|ml'
  '|bushels?|tons?|tonnes?|rs|rupees|much|many|rate|amount)',
);

/// "half of my 2 acres", "3 out of 10 acres".
final _partOf = justBefore(
  '(?:half|quarter|third|part|some|most|rest|\\d+|one|two|three|four|five)'
  '\\s+(?:out\\s+)?of(?:\\s+(?:the|my|our|these|this|total))*',
);
final _limit = justBefore(
  '(?:less|more|fewer|bigger|smaller|larger)\\s+than|under|below|above'
  '|up\\s+to|at\\s+(?:least|most)|minus',
);

/// "an acre and a half", "2 acres or 3", "1 acre each".
final _more = justAfter(
  'and\\s+(?:a\\s+)?(?:half|quarter)|(?:or|to)\\s+\\d+|each',
);

Fraction? _size(RegExpMatch match) {
  final part = match.namedGroup('part') ?? match.namedGroup('articlePart');
  if (part != null) {
    return switch (part.toLowerCase()) {
      'half' => (top: 1, bottom: 2),
      'quarter' => (top: 1, bottom: 4),
      _ => (top: 3, bottom: 4),
    };
  }
  final number = match.namedGroup('number');
  return number == null ? (top: 1, bottom: 1) : parseNumber(number);
}

AreaUnit _unit(String text) => switch (text.toLowerCase()) {
  final unit when unit.startsWith('ac') => AreaUnit.acre,
  final unit when unit.startsWith('h') => AreaUnit.hectare,
  final unit when unit.startsWith('p') => AreaUnit.perch,
  _ => AreaUnit.squareMetre,
};

/// [size] in tenths of [unit], or of a smaller unit when that is exact. Never
/// rounded.
({FieldArea area, bool converted})? _exact(Fraction size, AreaUnit unit) {
  final tenths = exactTimes(size, 10);
  if (tenths != null) {
    return (
      area: FieldArea(amountTenths: tenths, unit: unit),
      converted: false,
    );
  }
  final (smaller, count) = switch (unit) {
    AreaUnit.acre => (AreaUnit.perch, 160),
    AreaUnit.hectare => (AreaUnit.squareMetre, 10000),
    AreaUnit.perch || AreaUnit.squareMetre => (null, 0),
  };
  if (smaller == null) return null;
  final converted = exactTimes(size, count * 10);
  return converted == null
      ? null
      : (
          area: FieldArea(amountTenths: converted, unit: smaller),
          converted: true,
        );
}
