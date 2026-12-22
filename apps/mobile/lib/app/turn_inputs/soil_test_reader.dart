import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'input_reading.dart';
import 'message_text.dart';

/// Reads the farmer's own soil test: "pH" and a number from 3.0 to 10.0, and
/// the soil texture when one of the lime table's is named.
///
/// A pH the farmer wants ("raise the pH to 6.5", "ideal pH 6") is not a test.
/// Two values, a range, a negation or a number out of range give no value.
InputReading<SoilTestValues> readSoilTest(String message) {
  final values = <int, List<SourceSpan>>{};
  for (final match in _ph.allMatches(message)) {
    final number = match.namedGroup('number') ?? match.namedGroup('first')!;
    final before = message.substring(0, match.start);
    final after = message.substring(match.end);
    // "pH for 5 acres" and "pH, 5 kg" are other numbers.
    if (match.namedGroup('number') != null && _unit.hasMatch(after)) continue;
    if (wordsBefore(message, match.start).any(_wanted.contains)) continue;
    if (_range.hasMatch(after) ||
        negatedBefore(message, match.start) ||
        (match.namedGroup('first') != null &&
            partOfLongerNumber.hasMatch(before))) {
      return InputReading.none({ReaderNote.phUnclear});
    }
    final tenths = exactTimes(parseNumber(number)!, 10);
    if (tenths == null) return InputReading.none({ReaderNote.phNotExact});
    if (tenths < 30 || tenths > 100) {
      return InputReading.none({ReaderNote.phOutOfRange});
    }
    (values[tenths] ??= []).add(SourceSpan.of(match));
  }
  if (values.isEmpty) return InputReading.none();
  if (values.length > 1) return InputReading.none({ReaderNote.phUnclear});

  final (texture, textureSpans, notes) = _texture(message);
  final MapEntry(key: phTenths, value: spans) = values.entries.single;
  return InputReading.found(
    SoilTestValues(phTenths: phTenths, texture: texture),
    [...spans, ...textureSpans],
    notes,
  );
}

// Only words that link "pH" to its own value may stand between them.
const _link =
    '(?:value|level|reading|result|test|report|soil|field|land|is|was|of|at'
    '|as|in|on|my|the|it|its|shows?|showed|says?|said|came|now|only|about'
    '|around)';
const _phNumber = '\\d{1,2}(?:\\.\\d{1,3})?(?![\\d/]|\\.\\d)';
final _ph = wholeWords(
  'ph(?:[\\s:=,-]+$_link){0,5}[\\s:=~-]*(?<number>$_phNumber)'
  '|(?<first>$_phNumber)\\s*ph(?!\\s+(?:is|was|of|:|=))',
);

final _range = RegExp(
  r'^\s*(?:[-–—/]|to|or|and)\s*\d{1,2}(?:\.\d+)?'
  r'(?!\s*(?:\p{L}|%|\d))',
  caseSensitive: false,
  unicode: true,
);
final _unit = RegExp(
  r'^\s*(?:%|(?:kg|kgs|kilos?|g|grams?|l|lit(?:re|er)s?|ml|bags?|acres?|ac|ha'
  r'|hectares?|perch(?:es)?|days?|weeks?|months?|years?|plants?|times|cm|ft'
  r'|feet|inch(?:es)?|rs|tons?|tonnes?|samples?)(?!\p{L}))',
  caseSensitive: false,
  unicode: true,
);
const _wanted = {
  'if', 'need', 'needs', 'want', 'wants', 'best', 'ideal', 'optimum', //
  'optimal', 'recommended', 'suitable', 'target', 'required', 'correct',
  'prefer', 'prefers', 'like', 'likes', 'should', 'raise', 'reduce', 'lower',
  'increase', 'normal',
};

final _loam = wholeWords(
  '(?:(?<kind>sandy[\\s-]+clay|silty[\\s-]+clay|sandy|silty?|clay(?:ey)?)'
  '[\\s-]+)?loam',
);

(LimeTexture?, List<SourceSpan>, Set<ReaderNote>) _texture(String message) {
  const unclear = (null, <SourceSpan>[], {ReaderNote.textureUnclear});
  final textures = <LimeTexture>{};
  final spans = <SourceSpan>[];
  for (final match in _loam.allMatches(message)) {
    if (negatedBefore(message, match.start)) return unclear;
    final texture = switch (match.namedGroup('kind')?.toLowerCase()) {
      null => LimeTexture.loam,
      'sandy' => LimeTexture.sandyLoam,
      'clay' => LimeTexture.clayLoam,
      // Sandy clay loam and silt loam are other textures.
      _ => null,
    };
    if (texture == null) return unclear;
    textures.add(texture);
    spans.add(SourceSpan.of(match));
  }
  if (textures.isEmpty) return (null, const [], const {});
  return textures.length > 1 ? unclear : (textures.single, spans, const {});
}
