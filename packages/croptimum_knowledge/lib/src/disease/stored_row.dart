import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

// The limit the contract types put on identifiers and titles.
const int _maxTextLength = 4096;

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Reads a stored row, throwing `PortException(corrupt)` for a value that the
/// contract types would not take. Not exported.
extension StoredRow on Map<String, Object?> {
  /// Non-empty text of any length.
  String body(String column) {
    final value = this[column];
    if (value is! String || value.isEmpty) _reject(column);
    return value;
  }

  /// Non-empty text of at most 4096 characters.
  String text(String column) {
    final value = body(column);
    if (value.length > _maxTextLength) _reject(column);
    return value;
  }

  /// Like [text], or null where the column holds none.
  String? textOrNull(String column) =>
      this[column] == null ? null : text(column);

  /// A JSON list of non-empty texts.
  List<String> textList(String column) {
    final Object? value;
    try {
      value = jsonDecode(body(column));
    } on FormatException {
      _reject(column);
    }
    if (value is! List || value.isEmpty) _reject(column);
    return [
      for (final item in value)
        if (item is String && item.isNotEmpty) item else _reject(column),
    ];
  }

  /// A lowercase hexadecimal SHA-256.
  String digest(String column) {
    final value = body(column);
    if (!_sha256Pattern.hasMatch(value)) _reject(column);
    return value;
  }

  /// A boolean stored as 0 or 1.
  bool flag(String column) => switch (this[column]) {
    0 => false,
    1 => true,
    _ => _reject(column),
  };

  /// A UTC time with a four-digit year.
  DateTime utcTime(String column) {
    final value = DateTime.tryParse(body(column));
    if (value == null || !value.isUtc || value.year < 0 || value.year > 9999) {
      _reject(column);
    }
    return value;
  }

  /// An enum value, decoded by its [fromWire].
  T wire<T>(String column, T Function(String wire, String path) fromWire) {
    final value = body(column);
    try {
      return fromWire(value, column);
    } on DecodeException {
      _reject(column);
    }
  }

  Never _reject(String column) => throw PortException(
    PortErrorCode.corrupt,
    'the stored $column is missing or invalid',
  );
}
