// Rules shared by constructors, which throw ArgumentError, and decoders, which
// throw DecodeException. Not exported.

import 'decode_exception.dart';

/// Longest string accepted unless a field sets its own limit.
const int maxStringLength = 4096;

/// Most items in a list or map unless a field sets its own limit.
const int maxListItems = 32;

/// Task IDs `t1` to `t8`.
final RegExp taskIdPattern = RegExp(r'^t[1-8]$');

/// `agent.operation`.
final RegExp operationPattern = RegExp(r'^[a-z]+\.[a-z_]+$');

/// Stable gap codes, namespaced by agent.
final RegExp gapPattern = RegExp(r'^[a-z]+\.[a-z_]+$');

/// Stable codes explaining a decision, e.g. `link_down` or `cached_data.a.b`.
final RegExp reasonCodePattern = RegExp(r'^[a-z][a-z0-9_.]*$');

/// Input port names.
final RegExp portPattern = RegExp(r'^[a-z][a-zA-Z]*$');

/// What an input port accepts.
final RegExp portTypePattern = RegExp(
  r'^(text|artifact|payload:[A-Za-z][A-Za-z0-9]*)$',
);

/// Lowercase hexadecimal SHA-256.
final RegExp sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Simplified BCP 47 language tag.
final RegExp localePattern = RegExp(r'^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$');

/// A broken rule that involves more than one field.
typedef RuleViolation = ({String field, String message});

/// Constructor check for a non-empty string.
void checkString(
  String value,
  String name, {
  int maxLength = maxStringLength,
  RegExp? pattern,
}) {
  if (value.isEmpty) throw ArgumentError('$name must not be empty');
  if (value.length > maxLength) {
    throw ArgumentError('$name must be at most $maxLength characters');
  }
  if (pattern != null && !pattern.hasMatch(value)) {
    throw ArgumentError('$name has an invalid format');
  }
}

/// Constructor check for a lower bound.
void checkAtLeast(int value, int min, String name) {
  if (value < min) throw ArgumentError('$name must be at least $min');
}

/// Constructor check for a list or map size.
void checkSize(int size, String name, {int min = 0, int max = maxListItems}) {
  if (size < min) throw ArgumentError('$name needs at least $min items');
  if (size > max) throw ArgumentError('$name allows at most $max items');
}

/// Constructor check that a timestamp can be written and read back: UTC, with
/// a four-digit year.
void checkTimestamp(DateTime value, String name) {
  if (!value.isUtc) throw ArgumentError('$name must be UTC');
  if (value.year < 0 || value.year > 9999) {
    throw ArgumentError('$name must be in the years 0000 to 9999');
  }
}

/// Constructor check for text with no length limit of its own.
void checkNotEmpty(String value, String name) {
  if (value.isEmpty) throw ArgumentError('$name must not be empty');
}

/// Constructor check for a number from 0 to 1; rejects NaN.
void checkUnitInterval(double value, String name) {
  if (!(value >= 0 && value <= 1)) {
    throw ArgumentError('$name must be between 0 and 1');
  }
}

/// Constructor check for a finite number that is not negative; rejects NaN.
void checkNonNegative(double value, String name) {
  if (!(value >= 0 && value.isFinite)) {
    throw ArgumentError('$name must be a finite number, at least 0');
  }
}

/// Whether any value appears more than once.
bool hasRepeats(Iterable<Object> values) =>
    values.toSet().length != values.length;

/// Finds the enum value with the wire name [wire].
T enumFromWire<T extends Enum>(
  List<T> values,
  String Function(T value) wireName,
  String wire,
  String path,
) {
  for (final value in values) {
    if (wireName(value) == wire) return value;
  }
  throw DecodeException(path, 'unknown value');
}
