import 'decode_exception.dart';
import 'field_rules.dart';

/// Encoders for values that JSON has no type for.
abstract final class JsonWrite {
  /// UTC RFC 3339 with milliseconds; finer precision is dropped.
  static String toUtcIso(DateTime value) => DateTime.fromMillisecondsSinceEpoch(
    value.millisecondsSinceEpoch,
    isUtc: true,
  ).toIso8601String();
}

/// Reads one JSON object strictly and reports unread keys.
final class JsonReader {
  /// Starts reading [json], found at [path].
  JsonReader(Object? json, this.path)
    : _map = json is Map<String, Object?>
          ? json
          : throw DecodeException(path, 'expected an object');

  final Map<String, Object?> _map;

  /// JSON path of this object.
  final String path;

  final Set<String> _read = {};

  static final RegExp _timestampPattern = RegExp(
    r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$',
  );

  /// JSON path of [key] in this object.
  String pathOf(String key) => '$path.$key';

  /// Rejects the value of [key].
  Never fail(String key, String message) =>
      throw DecodeException(pathOf(key), message);

  /// The undecoded value of a required key.
  Object requireValue(String key) {
    final value = optionalValue(key);
    if (value == null) fail(key, 'missing required field');
    return value;
  }

  /// The undecoded value of an optional key; an explicit `null` is rejected.
  Object? optionalValue(String key) {
    _read.add(key);
    if (!_map.containsKey(key)) return null;
    final value = _map[key];
    if (value == null) fail(key, 'must not be null');
    return value;
  }

  /// A required non-empty string.
  String requireString(
    String key, {
    int maxLength = maxStringLength,
    RegExp? pattern,
  }) => asString(
    requireValue(key),
    pathOf(key),
    maxLength: maxLength,
    pattern: pattern,
  );

  /// A string that may be absent but not empty.
  String? optionalString(
    String key, {
    int maxLength = maxStringLength,
    RegExp? pattern,
  }) {
    final value = optionalValue(key);
    if (value == null) return null;
    return asString(value, pathOf(key), maxLength: maxLength, pattern: pattern);
  }

  /// A required whole number.
  int requireInt(String key, {int? min, int? max}) =>
      _asInt(requireValue(key), key, min, max);

  /// A whole number that may be absent.
  int? optionalInt(String key, {int? min, int? max}) {
    final value = optionalValue(key);
    return value == null ? null : _asInt(value, key, min, max);
  }

  /// A required finite number.
  double requireDouble(String key, {double? min, double? max}) =>
      _asDouble(requireValue(key), key, min, max);

  /// A finite number that may be absent.
  double? optionalDouble(String key, {double? min, double? max}) {
    final value = optionalValue(key);
    return value == null ? null : _asDouble(value, key, min, max);
  }

  /// A required boolean.
  bool requireBool(String key) => _asBool(requireValue(key), key);

  /// A boolean that may be absent.
  bool? optionalBool(String key) {
    final value = optionalValue(key);
    return value == null ? null : _asBool(value, key);
  }

  /// A required UTC timestamp with milliseconds.
  DateTime requireTimestamp(String key) => _asTimestamp(requireValue(key), key);

  /// A timestamp that may be absent.
  DateTime? optionalTimestamp(String key) {
    final value = optionalValue(key);
    return value == null ? null : _asTimestamp(value, key);
  }

  /// A required enum, decoded by its `fromWire`.
  T requireEnum<T>(String key, T Function(String wire, String path) fromWire) =>
      fromWire(requireString(key), pathOf(key));

  /// An enum that may be absent, decoded by its `fromWire`.
  T? optionalEnum<T>(
    String key,
    T Function(String wire, String path) fromWire,
  ) {
    final value = optionalString(key);
    return value == null ? null : fromWire(value, pathOf(key));
  }

  /// A required nested object.
  T requireObject<T>(String key, T Function(JsonReader r) decode) =>
      _asObject(requireValue(key), key, decode);

  /// A nested object that may be absent.
  T? optionalObject<T>(String key, T Function(JsonReader r) decode) {
    final value = optionalValue(key);
    return value == null ? null : _asObject(value, key, decode);
  }

  /// A required list with a bounded length.
  List<T> requireList<T>(
    String key,
    T Function(Object? item, String path) decode, {
    int minItems = 0,
    int maxItems = maxListItems,
  }) {
    final value = requireValue(key);
    if (value is! List<Object?>) fail(key, 'expected a list');
    if (value.length < minItems) fail(key, 'needs at least $minItems items');
    if (value.length > maxItems) fail(key, 'allows at most $maxItems items');
    return List.unmodifiable([
      for (final (index, item) in value.indexed)
        decode(item, '${pathOf(key)}[$index]'),
    ]);
  }

  /// A required object used as a map, with checked keys and a bounded size.
  Map<String, T> requireMap<T>(
    String key,
    T Function(Object? value, String path) decode, {
    required RegExp keyPattern,
    int maxEntries = maxListItems,
  }) => requireObject(key, (r) {
    if (r._map.length > maxEntries) {
      fail(key, 'allows at most $maxEntries entries');
    }
    return Map.unmodifiable({
      for (final name in r._map.keys)
        if (keyPattern.hasMatch(name))
          name: decode(r.requireValue(name), r.pathOf(name))
        else
          name: r.fail(name, 'invalid key'),
    });
  });

  /// Call last: throws if the object had keys nobody read.
  void done() {
    for (final key in _map.keys) {
      if (!_read.contains(key)) fail(key, 'unknown field');
    }
  }

  /// Checks a non-empty string found at [path], e.g. a list item.
  static String asString(
    Object? value,
    String path, {
    int maxLength = maxStringLength,
    RegExp? pattern,
  }) {
    if (value is! String) throw DecodeException(path, 'expected a string');
    if (value.isEmpty) throw DecodeException(path, 'must not be empty');
    if (value.length > maxLength) {
      throw DecodeException(path, 'must be at most $maxLength characters');
    }
    if (pattern != null && !pattern.hasMatch(value)) {
      throw DecodeException(path, 'invalid format');
    }
    return value;
  }

  bool _asBool(Object value, String key) {
    if (value is! bool) fail(key, 'expected a boolean');
    return value;
  }

  int _asInt(Object value, String key, int? min, int? max) {
    if (value is! int) fail(key, 'expected a whole number');
    if (min != null && value < min) fail(key, 'must be at least $min');
    if (max != null && value > max) fail(key, 'must be at most $max');
    return value;
  }

  double _asDouble(Object value, String key, double? min, double? max) {
    if (value is! num) fail(key, 'expected a number');
    if (!value.isFinite) fail(key, 'must be finite');
    if (min != null && value < min) fail(key, 'must be at least $min');
    if (max != null && value > max) fail(key, 'must be at most $max');
    return value.toDouble();
  }

  DateTime _asTimestamp(Object value, String key) {
    if (value is! String || !_timestampPattern.hasMatch(value)) {
      fail(key, 'expected a UTC timestamp with milliseconds');
    }
    final parsed = DateTime.parse(value);
    // DateTime.parse rolls impossible dates over, e.g. month 13.
    if (JsonWrite.toUtcIso(parsed) != value) fail(key, 'not a real date');
    return parsed;
  }

  T _asObject<T>(Object value, String key, T Function(JsonReader r) decode) {
    final reader = JsonReader(value, pathOf(key));
    final result = decode(reader);
    reader.done();
    return result;
  }
}
