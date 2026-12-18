import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// Largest integer that every JSON implementation reads exactly.
const int _maxSafeInteger = 9007199254740991;

/// Writes [value] as JSON in one fixed form: object keys sorted by UTF-16
/// code unit, no spaces.
///
/// Only objects with text keys, lists, text, integers, booleans and null are
/// accepted. Fractions are refused so that no number has two spellings; carry
/// them as whole units (for example tenths of a millimetre).
///
/// Throws [ArgumentError] for anything else.
String canonicalJson(Object? value) {
  final out = StringBuffer();
  _write(value, out);
  return out.toString();
}

/// SHA-256 of the UTF-8 bytes of [canonicalJson], as 64 lowercase hex digits.
///
/// Task runners use it as a result's `outputDigest`.
String canonicalDigest(Object? value) =>
    crypto.sha256.convert(utf8.encode(canonicalJson(value))).toString();

/// SHA-256 of raw bytes, such as a provider response body.
String bytesDigest(List<int> bytes) => crypto.sha256.convert(bytes).toString();

void _write(Object? value, StringBuffer out) {
  switch (value) {
    case null || bool():
      out.write(value);
    case int():
      if (value.abs() > _maxSafeInteger) {
        throw ArgumentError.value(value, 'value', 'integer is too large');
      }
      out.write(value);
    case String():
      // A lone surrogate has no UTF-8 form.
      if (value.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) {
        throw ArgumentError.value(value, 'value', 'unpaired surrogate');
      }
      out.write(jsonEncode(value));
    case List<Object?>():
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        _write(value[i], out);
      }
      out.write(']');
    case Map<Object?, Object?>():
      final keys = [
        for (final key in value.keys)
          key is String
              ? key
              : throw ArgumentError.value(key, 'key', 'must be text'),
      ]..sort();
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        out.write(jsonEncode(keys[i]));
        out.write(':');
        _write(value[keys[i]], out);
      }
      out.write('}');
    default:
      throw ArgumentError.value(
        value,
        'value',
        '${value.runtimeType} cannot be written',
      );
  }
}
