import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'input_reading.dart';
import 'message_text.dart';
import 'named_places.dart';

/// Reads the facts that choose between a crop's fertilizer tables: climatic
/// zone, water, cropping, growth habit, variety age and district.
///
/// Each fact stands alone: one that is unclear is left out with a note, and
/// the others are kept. [cropIsNotRice] says the message names another crop,
/// so that "paddy field" describes the land and not the crop.
InputReading<FertilizerConditions> readConditions(
  String message, {
  bool cropIsNotRice = false,
}) {
  final facts = _Facts(message);
  final zone = facts.choose(_zones(message), ReaderNote.zoneUnclear);
  final water = facts.choose(_water(message), ReaderNote.waterUnclear);
  final cropping = facts.choose([
    ..._mentions(message, _upland, CroppingSystem.upland),
    ..._afterRice(message),
    if (cropIsNotRice)
      ..._mentions(message, _riceLand, CroppingSystem.riceBased),
  ], ReaderNote.croppingUnclear);
  final habit = facts.choose([
    ..._mentions(message, _pole, GrowthHabit.pole),
    ..._mentions(message, _bush, GrowthHabit.bush),
  ], ReaderNote.growthHabitUnclear);
  final age = facts.choose(
    _ages(message, facts.notes),
    ReaderNote.varietyAgeUnclear,
  );
  final district = facts.choose([
    // Where the farmer is does not depend on "if", "when" or "be": in "what
    // will it be like in Galle" the place is stated.
    for (final place in namedPlacesIn(message))
      (
        value: place.district.replaceAll('_', ' '),
        span: place.span,
        stated: !negatedBefore(message, place.span.start),
      ),
  ], ReaderNote.severalDistricts);

  if (facts.spans.isEmpty) return InputReading.none(facts.notes);
  return InputReading.found(
    FertilizerConditions(
      zone: zone,
      water: water,
      cropping: cropping,
      growthHabit: habit,
      varietyAgeTenthsMonths: age,
      district: district,
    ),
    facts.spans..sort((a, b) => a.start.compareTo(b.start)),
    facts.notes,
  );
}

/// One place a fact is mentioned. [stated] is false for a mention that is
/// negated, only supposed, or about another time: it can remove a value but
/// not give one.
typedef _Mention<T> = ({T value, SourceSpan span, bool stated});

class _Facts {
  _Facts(this.message);

  final String message;
  final spans = <SourceSpan>[];
  final notes = <ReaderNote>{};

  /// The one value that is stated and nowhere denied.
  T? choose<T extends Object>(List<_Mention<T>> mentions, ReaderNote unclear) {
    if (mentions.isEmpty) return null;
    final stated = mentions.where((m) => m.stated).toList();
    final values = {for (final mention in stated) mention.value};
    final denied = mentions.any((m) => !m.stated && values.contains(m.value));
    if (values.length != 1 || denied) {
      notes.add(unclear);
      return null;
    }
    spans.addAll(stated.map((mention) => mention.span));
    return values.single;
  }
}

List<_Mention<T>> _mentions<T>(String message, RegExp pattern, T value) => [
  for (final match in pattern.allMatches(message))
    (
      value: value,
      span: SourceSpan.of(match),
      stated: _isStated(message, match),
    ),
];

/// Whether the message says [match] is so, rather than denying, supposing or
/// asking it ("irrigated or not").
bool _isStated(String message, Match match) =>
    !negatedBefore(message, match.start) &&
    !_supposed(message, match.start) &&
    !_orNot.hasMatch(message.substring(match.end));

final _orNot = justAfter('or\\s+not');

/// "if irrigated", "should be irrigated", "last year I ...".
bool _supposed(String message, int index) =>
    wordsBefore(message, index).any(_supposing.contains) ||
    _otherTime.hasMatch(clauseBefore(message, index));

const _supposing = {'if', 'whether', 'unless', 'when', 'until', 'be'};
final _otherTime = wholeWords(
  'last\\s+(?:year|season|time|maha|yala)|used\\s+to|previously|formerly'
  '|next\\s+(?:year|season|maha|yala)',
);

// -- zone --------------------------------------------------------------------

const _zoneNames = 'dry|wet|intermediate';
final _zone = wholeWords(
  '($_zoneNames)(?:\\s*(?:and|or|/|,)\\s*($_zoneNames))?[\\s-]+zones?',
);

List<_Mention<ClimaticZone>> _zones(String message) => [
  for (final match in _zone.allMatches(message))
    for (final name in [match[1]!, ?match[2]])
      (
        value: ClimaticZone.values.byName(name.toLowerCase()),
        span: SourceSpan.of(match),
        stated: _isStated(message, match),
      ),
];

// -- water -------------------------------------------------------------------

const _source = 'tank|canal|drip|well|sprinkler';
final _irrigated = wholeWords(
  'irrigated|(?:under|with|have|has|got|using)(?:\\s+(?:the|a|an|good|proper'
  '|minor|major|$_source)){0,3}\\s+irrigation|(?:$_source)\\s+irrigation'
  '|(?:tank|canal)\\s+water',
);
final _rainfed = wholeWords(
  'rain[\\s-]*(?:fed|grown)|(?:depend(?:s|ing|ent)?|rel(?:y|ies|ying))\\s+'
  '(?:only\\s+)?on\\s+(?:the\\s+)?rain(?:fall|s|\\s*water)?'
  '|(?:only|just)\\s+(?:the\\s+)?rain\\s*water|rain\\s*water\\s+only',
);

/// "I grow maize with the rain". After "plant" or "sow" it would be a time.
final _withTheRain = wholeWords(
  '(?<=\\bwith\\s(?:the\\s)?(?:maha\\s|yala\\s|monsoon\\s)?)rains?',
);
final _growing = wholeWords(
  '(?:grow|grew|grown|growing|cultivat(?:e|ed|ing)|farm(?:ed|ing)?)',
);

/// A denial of irrigation that can only mean the crop lives on rain.
final _noIrrigation = wholeWords(
  '(?:no|without|don[\'’]?t\\s+have|do\\s+not\\s+have)(?:\\s+(?:any|proper|an?'
  '|the))?\\s+(?:irrigation|water\\s+supply|irrigation\\s+water)'
  '|(?:non|un|not)[\\s-]*irrigated',
);
final _weDoNotIrrigate = wholeWords(
  '(?:i|we)\\s+(?:don[\'’]?t|do\\s+not|never)\\s+irrigate',
);
final _weCannotIrrigate = wholeWords(
  '(?:can[\'’]?t|cannot|can\\s+not|couldn[\'’]?t|won[\'’]?t|don[\'’]?t'
  '|do\\s+not|no(?:t)?\\s+(?:longer|enough))\\s+(?:irrigate|water)'
  '|no\\s+water|not\\s+irrigating',
);
final _weIrrigate = wholeWords('(?:i|we)\\s+irrigate');

/// "I irrigated yesterday" tells when, not how the crop is grown.
final _wateringEvent = justBefore(
  'i|we|just|been|had|already|haven[\'’]?t|hasn[\'’]?t|not\\s+been',
);
final _notYet = justAfter(
  '(?:\\w+\\s+){0,4}?(?:yet|today|now|this\\s+week|since|for\\s+\\w+\\s+'
  '(?:days?|weeks?)|every|often|daily|much|enough|at\\s+night|during|when|while'
  '|after|before|until)',
);
final _sprayTank = {'spray', 'sprayer', 'per', 'litre', 'liter', 'l', 'mix'};
final _asking = {
  'should', 'can', 'could', 'do', 'did', 'must', 'may', 'how', 'often', //
  'before', 'after', 'would', 'will', 'shall',
};

List<_Mention<WaterRegime>> _water(String message) {
  final mentions = <_Mention<WaterRegime>>[];
  // Read first, so that "not irrigated" is not also seen as "irrigated".
  final taken = <SourceSpan>[];
  void add(RegExp pattern, WaterRegime value, bool Function(Match m) stated) {
    for (final match in pattern.allMatches(message)) {
      if (taken.any((s) => match.start < s.end && match.end > s.start)) {
        continue;
      }
      final span = SourceSpan.of(match);
      taken.add(span);
      mentions.add((value: value, span: span, stated: stated(match)));
    }
  }

  void deny(Match match) {
    // The field was irrigated or can be: neither regime is certain.
    final span = SourceSpan.of(match);
    mentions
      ..add((value: WaterRegime.irrigated, span: span, stated: false))
      ..add((value: WaterRegime.rainfed, span: span, stated: false));
  }

  for (final pattern in [_noIrrigation, _weDoNotIrrigate]) {
    for (final match in pattern.allMatches(message)) {
      final partial =
          _notYet.hasMatch(message.substring(match.end)) ||
          _wateringEvent.hasMatch(message.substring(0, match.start)) ||
          wordsBefore(
            message,
            match.start,
          ).any(const {'have', 'has', 'why', 'even'}.contains) ||
          negatedBefore(message, match.start) ||
          _supposed(message, match.start);
      taken.add(SourceSpan.of(match));
      if (partial) {
        deny(match);
      } else {
        final span = SourceSpan.of(match);
        mentions
          ..add((value: WaterRegime.rainfed, span: span, stated: true))
          ..add((value: WaterRegime.irrigated, span: span, stated: false));
      }
    }
  }
  for (final match in _weCannotIrrigate.allMatches(message)) {
    if (taken.any((s) => match.start < s.end && match.end > s.start)) continue;
    taken.add(SourceSpan.of(match));
    deny(match);
  }
  bool plain(Match m) => _isStated(message, m);
  add(_rainfed, WaterRegime.rainfed, plain);
  for (final match in _withTheRain.allMatches(message)) {
    if (!_growing.hasMatch(clauseBefore(message, match.start))) continue;
    mentions.add((
      value: WaterRegime.rainfed,
      span: SourceSpan.of(match),
      stated: plain(match),
    ));
  }
  add(_weIrrigate, WaterRegime.irrigated, (m) {
    final before = wordsBefore(message, m.start, count: 2);
    return plain(m) && !before.any(_asking.contains);
  });
  add(_irrigated, WaterRegime.irrigated, (m) {
    final before = message.substring(0, m.start);
    final event =
        m[0]!.toLowerCase() == 'irrigated' && _wateringEvent.hasMatch(before);
    final spray = wordsBefore(message, m.start).any(_sprayTank.contains);
    return plain(m) && !event && !spray;
  });
  return mentions;
}

// -- cropping ----------------------------------------------------------------

final _upland = wholeWords('up[\\s-]?land|high[\\s-]?land');
final _riceLand = wholeWords('(?:paddy|rice)\\s+(?:land|field)s?');
final _riceBefore = wholeWords(
  '(?:after|following)(?:\\s+(?:the|my|harvesting))*\\s+(?:paddy|rice)'
  '|(?:paddy|rice)[\\s-]+based',
);
final _riceStep = justAfter(
  'plant\\w*|transplant\\w*|sow\\w*|seed\\w*|germinat\\w*|emerg\\w*'
  '|flower\\w*',
);

/// "After paddy", but not "two weeks after paddy transplanting".
List<_Mention<CroppingSystem>> _afterRice(String message) => [
  for (final mention in _mentions(
    message,
    _riceBefore,
    CroppingSystem.riceBased,
  ))
    if (!_riceStep.hasMatch(message.substring(mention.span.end))) mention,
];

// -- growth habit ------------------------------------------------------------

const _kind = 'beans?|variet(?:y|ies)|types?';
final _pole = wholeWords('(?:pole|climbing)[\\s-]+(?:$_kind)');
final _bush = wholeWords('(?:bush|dwarf)[\\s-]+(?:$_kind)');

// -- variety age -------------------------------------------------------------

// "3 month old paddy" is the age of the plants, so "old" never matches.
const _age = '(?<number>$numberPattern)[\\s-]*(?<unit>months?|days?)';
final _ageBefore = wholeWords(
  '$_age(?:[\\s-]+(?:age|duration|maturity|paddy|rice|seed))*[\\s-]+'
  '(?:variet(?:y|ies)|types?)',
);
final _ageAfter = wholeWords(
  'variety(?:\\s+(?:is|of|takes|matures|in|a|with|about))*\\s+$_age'
  '(?!\\s*(?:old|ago|after|back|before))',
);

List<_Mention<int>> _ages(String message, Set<ReaderNote> notes) {
  final mentions = <_Mention<int>>[];
  for (final match in [
    ..._ageBefore.allMatches(message),
    ..._ageAfter.allMatches(message),
  ]) {
    final number = match.namedGroup('number')!;
    final start = match.start + match[0]!.indexOf(number);
    final days = match.namedGroup('unit')!.toLowerCase().startsWith('day');
    final value = parseNumber(number);
    final tenths = value == null
        ? null
        : days
        ? _ageClass(value)
        : exactTimes(value, 10);
    if (tenths == null ||
        tenths < 20 ||
        tenths > 70 ||
        partOfLongerNumber.hasMatch(message.substring(0, start))) {
      notes.add(ReaderNote.varietyAgeUnclear);
      return const [];
    }
    if (days) notes.add(ReaderNote.varietyAgeFromDays);
    mentions.add((
      value: tenths,
      span: SourceSpan.of(match),
      stated: _isStated(message, match),
    ));
  }
  return mentions;
}

/// The tables' 3, 3½ and 4 month classes, for a variety within a week of one.
int? _ageClass(Fraction days) {
  final whole = exactTimes(days, 1);
  if (whole == null) return null;
  for (final tenths in const [30, 35, 40]) {
    if ((whole - tenths * 3).abs() <= 7) return tenths;
  }
  return null;
}
