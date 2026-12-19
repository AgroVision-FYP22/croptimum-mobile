import 'package:unorm_dart/unorm_dart.dart' as unorm;

// The characters Python's str.split() treats as space. Dart's \s and trim()
// differ: they miss U+001C to U+001F and include U+FEFF.
final RegExp _whitespace = RegExp(
  r'[\t\n\v\f\r\x1c-\x1f \x85\xa0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+',
);

/// NFC, lowercase, trimmed, whitespace collapsed: the form of the pack's
/// `alias_norm`, as written by the Python build tool.
String normalizeName(String text) => unorm
    .nfc(text)
    .toLowerCase()
    .split(_whitespace)
    .where((part) => part.isNotEmpty)
    .join(' ');
