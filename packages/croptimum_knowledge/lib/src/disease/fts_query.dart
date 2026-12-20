// The characters the unicode61 tokenizer builds words from.
final RegExp _wordCharacter = RegExp(r'[\p{L}\p{N}\p{Co}]', unicode: true);

/// An FTS5 MATCH string that requires every word of [name], a normalised name,
/// or null if it has none.
///
/// Each word is quoted, so nothing the user typed is read as query syntax. A
/// quoted word of punctuation alone would match nothing, so it is left out.
String? buildMatchQuery(String name) {
  final phrases = [
    // A NUL would end the query string early.
    for (final word in name.replaceAll('\u0000', '').split(' '))
      if (_wordCharacter.hasMatch(word)) '"${word.replaceAll('"', '""')}"',
  ];
  return phrases.isEmpty ? null : phrases.join(' AND ');
}
