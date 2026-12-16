/// Unicode Normalization Form C, so that equal text has equal bytes.
///
/// Some Sinhala and Tamil vowel signs can be stored as one code point or two.
/// Both look the same and hash differently.
library;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Call this wherever text enters the app: user input, the cloud bridge and
/// the knowledge-pack build.
String toNfc(String text) => _plain(text) ? text : unorm.nfc(text);

bool isNfc(String text) => _plain(text) || unorm.nfc(text) == text;

/// Text made only of characters below U+0300 is always already in NFC.
bool _plain(String text) => text.codeUnits.every((unit) => unit < 0x300);
