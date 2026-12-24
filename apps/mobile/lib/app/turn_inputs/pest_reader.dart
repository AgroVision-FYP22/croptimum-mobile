import 'input_reading.dart';
import 'message_text.dart';
import 'pest_names.dart';

/// Reads the one pest a message names.
///
/// The value is the pest pack's own name for a pest it lists, so the lookup
/// finds it, and the plain name of one it does not. Two pests, or a pest the
/// message rules out, give no value. A longer name wins over one inside it, so
/// "fall armyworm" is never read as the pack's army worm.
InputReading<String> readPestName(String message) {
  final notes = <ReaderNote>{};
  final spans = <SourceSpan>[];
  final names = <String>{};
  for (final match in _pattern.allMatches(message)) {
    final before = message.substring(0, match.start);
    final after = message.substring(match.end);
    if (_notThePest.hasMatch(after)) continue;
    if (_ruledOut.hasMatch(before)) {
      notes.add(ReaderNote.pestRuledOut);
      continue;
    }
    spans.add(SourceSpan.of(match));
    names.add(_names[_key(match[1]!)]!);
  }
  if (names.length > 1) {
    return InputReading.none({...notes, ReaderNote.severalPests});
  }
  return names.isEmpty
      ? InputReading.none(notes)
      : InputReading.found(names.single, spans, notes);
}

/// The words of every pest name in [message], also of one ruled out.
List<SourceSpan> pestSpansIn(String message) => [
  for (final match in _pattern.allMatches(message)) SourceSpan.of(match),
];

/// "Leaf-hopper" and "leaf  hopper" are one name.
String _key(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'[\s-]+'), ' ');

final _names = <String, String>{
  for (final names in otherPestNames)
    for (final name in names)
      for (final form in _forms(name)) form: names.first,
  for (final MapEntry(key: pack, value: others) in packPestNames.entries)
    for (final name in [if (!_ownNameIsWider.contains(pack)) pack, ...others])
      for (final form in _forms(name)) form: pack,
};

/// A farmer's "army worm" is not always the pack's species of that name.
const _ownNameIsWider = {'army worm'};

/// The name, and the plural of one in "-fly". Other plurals only add "s".
List<String> _forms(String name) {
  final key = _key(name);
  return [
    key,
    if (key.endsWith('fly')) '${key.substring(0, key.length - 1)}ies',
  ];
}

/// Group 1 is the name without its plural "s".
final _pattern = () {
  final keys = _names.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  String flexible(String key) =>
      key.split(' ').map(RegExp.escape).join(r'[\s-]+');
  return wholeWords('(${keys.map(flexible).join('|')})s?');
}();

/// A product or a plant named after a pest, or a sign that it is no problem.
final _notThePest = justAfter(
  r'(?:resistan(?:t|ce)|toleran(?:t|ce)|free|proof)',
);

final _ruledOut = justBefore(
  "(?:not|no|\\p{L}+n['’]t|without|never|no\\s+longer|no\\s+more|instead\\s+of"
  '|rather\\s+than)(?:\\s+(?:a|an|any|the|have|see|seen|find|found|got|about))*',
);
