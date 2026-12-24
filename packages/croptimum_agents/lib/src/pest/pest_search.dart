/// The words to search a pest's profile with, from the farmer's [question].
///
/// The search ranks passages by how rare a word is. With the whole question,
/// the pest's own name decides, and "how do I control it?" is answered with
/// what the pest eats. So only the wanted section is searched for. A question
/// that asks for nothing special gets the cultural control advice, which is
/// the first step of integrated pest management.
String pestSearchWords(String question) {
  final text = question.toLowerCase();
  if (_biological.hasMatch(text)) return 'control biological';
  if (_chemical.hasMatch(text)) return 'control chemical';
  if (_control.hasMatch(text)) return 'control cultural';
  for (final (pattern, section) in _sections) {
    if (pattern.hasMatch(text)) return section;
  }
  return 'control cultural';
}

RegExp _words(String words) => RegExp('\\b($words)\\b');

// Before the chemical words, for "without poison".
final _biological = _words(
  'natural|naturally|organic|biological|enemy|enemies|predators?|without',
);
final _chemical = _words(
  'spray|sprays|spraying|chemicals?|pesticides?|insecticides?|poison|medicine',
);
final _control = _words(
  'control|stop|kill|treat|treatment|rid|manage|prevent|protect|cure|fight|'
  'avoid|remedy',
);
final _sections = [
  (_words('damage|symptoms?|signs?|harm|harmful'), 'damage symptoms'),
  (_words('life ?cycle|breeds?|eggs?|hatch'), 'lifecycle'),
  (_words('recogni[sz]e|appearance|colou?r'), 'identity description'),
  (_words('hosts?|(which|what|other) (crops|plants)'), 'host crops'),
];
