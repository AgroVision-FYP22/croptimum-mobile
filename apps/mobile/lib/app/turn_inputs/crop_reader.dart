import 'package:croptimum_contracts/croptimum_contracts.dart'
    show Crop, SoilCropName;

import 'input_reading.dart';
import 'message_text.dart';
import 'other_crops.dart';

/// The crops the disease agent covers, for an app without the soil pack. The
/// other spellings and crops come from [otherCropNames].
final diseaseCropNames = List<SoilCropName>.unmodifiable([
  for (final crop in Crop.values) (name: crop.wireName, cropId: crop.wireName),
]);

/// Reads the one crop a message is about, from the names the soil pack knows
/// and [otherCropNames].
///
/// The value of a pack crop is the pack's own spelling of the name, so the
/// agent resolves it to the same crop. For another crop the agent says that its
/// guides do not list it. A message that names two crops, or rules one out
/// without naming another, gives no value.
class CropReader {
  CropReader(Iterable<SoilCropName> names) {
    for (final entry in names) {
      final name = entry.name.trim().toLowerCase();
      if (name.isEmpty || _englishWords.contains(name)) continue;
      (_cropIds[_key(name)] ??= {}).add(entry.cropId);
      _names[_key(name)] = name;
    }
    if (_names.isNotEmpty) _addOtherCrops();
    final longestFirst = _names.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    _pattern = longestFirst.isEmpty
        ? null
        : wholeWords('(${longestFirst.map(_flexible).join('|')})(?:es|s)?');
  }

  /// A crop the pack knows by one name keeps the pack's name for the others.
  void _addOtherCrops() {
    for (final names in otherCropNames) {
      final known = names.map(_key).where(_names.containsKey).firstOrNull;
      for (final name in names) {
        final key = _key(name);
        if (_names.containsKey(key)) continue;
        _names[key] = known == null ? name : _names[known]!;
        _cropIds[key] = known == null
            ? {'other:${names.first}'}
            : _cropIds[known]!;
      }
    }
  }

  /// Names in the pack that are other words in an English message.
  static const _englishWords = {'til', 'ala', 'vee'};

  final _cropIds = <String, Set<String>>{};
  final _names = <String, String>{};
  late final RegExp? _pattern;

  /// [pestSpans] are the pest names in [message]. A crop inside one, as in
  /// "chilli thrips", counts only when no other crop is named.
  InputReading<String> read(
    String message, {
    List<SourceSpan> pestSpans = const [],
  }) {
    final pattern = _pattern;
    if (pattern == null) return InputReading.none();
    final mentions = <({SourceSpan span, String name, Set<String> ids})>[];
    final weaker = <({SourceSpan span, String name, Set<String> ids})>[];
    final notes = <ReaderNote>{};
    for (final match in pattern.allMatches(message)) {
      final before = message.substring(0, match.start);
      final after = message.substring(match.end);
      final key = _key(match[1]!);
      if (_isOtherCrop(key, before, after)) {
        notes.add(ReaderNote.otherCrop);
        continue;
      }
      if (_material.hasMatch(after)) continue;
      if (_ruledOut.hasMatch(before) ||
          (_previous.hasMatch(before) && !_growthStep.hasMatch(after))) {
        notes.add(ReaderNote.cropRuledOut);
        continue;
      }
      final mention = (
        span: SourceSpan.of(match),
        name: _names[key]!,
        ids: _cropIds[key]!,
      );
      // "Beans in my paddy field" is about beans. "Beans and my paddy field"
      // is about both.
      final isLand =
          _rice.contains(key) &&
          _land.hasMatch(after) &&
          !_listedBefore(before, pattern) &&
          !_listedAfter(after, pattern);
      final inPestName = pestSpans.any(
        (pest) => pest.start <= match.start && match.end <= pest.end,
      );
      (isLand || inPestName ? weaker : mentions).add(mention);
    }
    final used = mentions.isEmpty ? weaker : mentions;
    if (used.isEmpty || notes.contains(ReaderNote.otherCrop)) {
      return InputReading.none(notes);
    }
    final ids = {for (final mention in used) ...mention.ids};
    if (ids.length > 1) {
      return InputReading.none({...notes, ReaderNote.severalCrops});
    }
    // A crop both ruled out and named is a contradiction only when it is the
    // same one, which cannot be told apart from a change of mind.
    if (notes.contains(ReaderNote.cropRuledOut) &&
        _ruledOutIds(message, pattern).contains(ids.single)) {
      return InputReading.none(notes);
    }
    return InputReading.found(used.first.name, [
      for (final mention in used) mention.span,
    ], notes);
  }

  /// Whether [before] ends in another crop and "and" or the like.
  static bool _listedBefore(String before, RegExp crops) {
    final joiner = _joinerBefore.firstMatch(before);
    if (joiner == null) return false;
    return crops.allMatches(before).any((crop) => crop.end == joiner.start);
  }

  static bool _listedAfter(String after, RegExp crops) {
    final joiner = _joinerAfter.firstMatch(after);
    return joiner != null && crops.matchAsPrefix(after, joiner.end) != null;
  }

  static final _joinerBefore = RegExp(
    r'\s*(?:,|&|\+|/|\s(?:and|or|plus)\s)+\s*(?:(?:for|on|in|the|my|our|also)\s+)*$',
    caseSensitive: false,
  );
  static final _joinerAfter = RegExp(
    r'^\s*(?:lands?|fields?|soils?)\s*(?:,|&|\+|/|\s(?:and|or|plus)\s)+\s*'
    r'(?:(?:for|on|in|the|my|our|also)\s+)*',
    caseSensitive: false,
  );

  Set<String> _ruledOutIds(String message, RegExp pattern) => {
    for (final match in pattern.allMatches(message))
      if (_ruledOut.hasMatch(message.substring(0, match.start)))
        ..._cropIds[_key(match[1]!)]!,
  };

  static bool _isOtherCrop(String key, String before, String after) {
    final qualifier = _otherCrops[key.split(' ').last];
    return (qualifier != null && qualifier.hasMatch(before)) ||
        _otherCropAfter.hasMatch(after);
  }

  /// One form for "yard-long bean", "yard long  bean" and "lady’s finger".
  static String _key(String name) => name
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'[\s-]+'), ' ')
      .trim();

  static String _flexible(String name) =>
      _key(name)
          .split(' ')
          .map((word) => RegExp.escape(word).replaceAll("'", "['’]"))
          .join(r'[\s-]+');

  static const _rice = {'paddy', 'rice', 'rice paddy'};
  static final _land = justAfter('lands?|fields?|soils?');

  /// Different crops whose names end in one the pack knows.
  static final _otherCrops = {
    'potato': justBefore('sweet'),
    'potatoes': justBefore('sweet'),
    for (final bean in ['bean', 'beans'])
      bean: justBefore(
        'winged|broad|lima|butter|jack|sword|velvet|coffee|cocoa|vanilla',
      ),
    'cabbage': justBefore('chinese'),
    'tomato': justBefore('tree'),
  };
  static final _otherCropAfter = justAfter('peppers?|ginger|orchids?');

  /// Something made of a crop, not the crop in the field.
  static final _material = justAfter(
    'straw|husks?|hulls?|bran|stubble|peels?|flour|ash|dust|spoons?|cups?'
    '|bags?|oil|extracts?|juice|powder|cake|meal|coir|pith|shells?|fronds?'
    '|grounds|waste|residues?|starch',
  );

  static final _ruledOut = justBefore(
    '(?:(?:not|no|isn[\'’]?t|without|instead\\s+of|except|rather\\s+than)'
    '|(?:not|never|stopped|n[\'’]t|don[\'’]?t|cannot|no\\s+longer)\\s+'
    '(?:grow|growing|plant|planting|have|cultivate|cultivating|farm|farming))'
    '(?:\\s+(?:for|a|an|the|my|any|about|on))*',
  );

  /// The crop that was in the field before.
  static final _previous = justBefore(
    '(?:after|previous|earlier|following)(?:\\s+(?:the|my|a|last|harvesting))*',
  );
  static final _growthStep = justAfter(
    'plant\\w*|transplant\\w*|sow\\w*|seed\\w*|germinat\\w*|emerg\\w*'
    '|flower\\w*|fruit\\w*',
  );
}
