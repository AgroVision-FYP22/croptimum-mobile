/// One byte-for-byte JSON form, following RFC 8785 for the values Croptimum
/// uses: objects, lists, strings, integers, booleans and null.
///
/// Fractions travel as decimal strings, so doubles are rejected. Strings must
/// already be in Unicode NFC (see `toNfc`). Others are rejected, not changed,
/// which is stricter than the RFC.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

import '../common/ids.dart';
import 'nfc.dart';

/// Largest serialized request or result.
const int maxDocumentBytes = 64 * 1024;

/// Largest integer that every JSON implementation reads exactly.
const int _maxSafeInteger = 9007199254740991;

/// Writes [value] with sorted keys and no spaces.
///
/// Throws [ArgumentError] for anything outside the supported values.
String canonicalJson(Object? value) {
  final out = StringBuffer();
  _write(value, out);
  return out.toString();
}

/// The digest of the UTF-8 bytes of [canonicalJson].
Sha256 canonicalSha256(Object? value) {
  final bytes = utf8.encode(canonicalJson(value));
  return Sha256.parse(crypto.sha256.convert(bytes).toString());
}

/// Decodes text that Croptimum wrote itself.
///
/// Anything not already in canonical form is rejected, which also catches
/// duplicate keys that [jsonDecode] would silently drop. Use [jsonDecode] for
/// JSON from providers and the cloud.
///
/// Throws [FormatException].
Object? decodeCanonicalJson(String text, {int maxBytes = maxDocumentBytes}) {
  if (utf8.encode(text).length > maxBytes) {
    throw const FormatException('Document is too large');
  }
  final Object? value = jsonDecode(text);
  final String rewritten;
  try {
    rewritten = canonicalJson(value);
  } on ArgumentError catch (error) {
    throw FormatException('Unsupported value: ${error.message}');
  }
  if (rewritten != text) {
    throw const FormatException('Document is not in canonical form');
  }
  return value;
}

void _write(Object? value, StringBuffer out) {
  switch (value) {
    case null || bool():
      out.write(value);
    case int():
      if (value.abs() > _maxSafeInteger) {
        throw ArgumentError('integer $value is too large');
      }
      out.write(value);
    case String():
      _writeString(value, out);
    case List<Object?>():
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        _write(value[i], out);
      }
      out.write(']');
    case Map<Object?, Object?>():
      // Dart compares strings by UTF-16 code unit, the order RFC 8785 wants.
      final keys = [
        for (final key in value.keys)
          key is String ? key : throw ArgumentError('key $key is not a string'),
      ]..sort();
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        _writeString(keys[i], out);
        out.write(':');
        _write(value[keys[i]], out);
      }
      out.write('}');
    default:
      throw ArgumentError('${value.runtimeType} cannot be written');
  }
}

void _writeString(String value, StringBuffer out) {
  // A surrogate without its partner has no UTF-8 form.
  if (value.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) {
    throw ArgumentError('string has an unpaired surrogate');
  }
  if (!isNfc(value)) throw ArgumentError('string is not in Unicode NFC');
  out.write(jsonEncode(value));
}
