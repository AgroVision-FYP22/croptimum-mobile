import '../common/decimal.dart';
import '../common/instant.dart';
import 'nfc.dart';

/// A decoding failure that names the field, such as `evidence[2].issuedAt`.
final class JsonReadException extends FormatException {
  const JsonReadException(this.path, String problem) : super(problem);

  final String path;

  @override
  String toString() => 'JsonReadException at $path: $message';
}

/// Reads one decoded JSON object, field by field.
///
/// Every accessor requires its field unless wrapped in [optional]. After the
/// builder returns, any field it did not read is an error.
final class JsonReader {
  JsonReader._(this._json, this._path, this._ignoreUnknown);

  /// Default longest list. Pass `max` where a field legitimately needs more.
  static const int defaultMaxItems = 32;

  final Map<String, Object?> _json;
  final String _path;
  final bool _ignoreUnknown;
  final Set<String> _used = {};

  /// Builds a value from [json].
  ///
  /// Set [ignoreUnknown] only for data from another system, such as the cloud,
  /// which may add fields before the app is updated. It applies to nested
  /// objects too.
  static T read<T>(
    Object? json,
    T Function(JsonReader reader) build, {
    bool ignoreUnknown = false,
  }) => _object(json, r'$', ignoreUnknown, build);

  static T _object<T>(
    Object? json,
    String path,
    bool ignoreUnknown,
    T Function(JsonReader reader) build,
  ) {
    // Also accepts an untyped map, such as a bare `{}`, if its keys are text.
    if (json is! Map || json.keys.any((key) => key is! String)) {
      throw JsonReadException(path, 'expected an object');
    }
    final fields = json.cast<String, Object?>();
    final reader = JsonReader._(fields, path, ignoreUnknown);
    final T result;
    try {
      result = build(reader);
    } on JsonReadException {
      rethrow;
    } on FormatException catch (error) {
      // A value object rejected the combination of fields.
      throw JsonReadException(path, error.message);
    }
    if (!ignoreUnknown) {
      for (final key in fields.keys) {
        if (!reader._used.contains(key)) {
          throw JsonReadException('$path.$key', 'unknown field');
        }
      }
    }
    return result;
  }

  /// Returns null if [key] is absent or null, otherwise calls [readValue].
  T? optional<T>(String key, T Function(String key) readValue) {
    if (_json[key] != null) return readValue(key);
    _used.add(key);
    return null;
  }

  /// Requires the schema version field `v` to be [supported].
  void version(int supported) {
    final found = integer('v');
    if (found != supported) {
      throw JsonReadException(_at('v'), 'unsupported version $found');
    }
  }

  /// A string in Unicode NFC.
  String string(String key) => _text(_take(key), _at(key));

  int integer(String key) => _as<int>(_take(key), _at(key), 'an integer');

  bool boolean(String key) => _as<bool>(_take(key), _at(key), 'a boolean');

  Decimal decimal(String key) => parsed(key, Decimal.parse);

  Instant instant(String key) => parsed(key, Instant.parse);

  /// A string checked by [parse], such as `TurnId.parse`.
  T parsed<T>(String key, T Function(String text) parse) =>
      _parse(string(key), _at(key), parse);

  /// A string that must be one of the keys of [wireNames].
  T choice<T>(String key, Map<String, T> wireNames) {
    final name = string(key);
    return wireNames[name] ??
        (throw JsonReadException(_at(key), 'unknown value "$name"'));
  }

  T object<T>(String key, T Function(JsonReader reader) build) =>
      _object(_take(key), _at(key), _ignoreUnknown, build);

  /// A list of objects.
  List<T> objects<T>(
    String key,
    T Function(JsonReader reader) build, {
    int max = defaultMaxItems,
  }) => _list(
    key,
    max,
    (item, path) => _object(item, path, _ignoreUnknown, build),
  );

  /// An object whose every field is an object, such as named task inputs.
  Map<String, T> entries<T>(
    String key,
    T Function(JsonReader reader) build, {
    int max = defaultMaxItems,
  }) => object(key, (map) {
    if (map._json.length > max) {
      throw JsonReadException(map._path, 'more than $max entries');
    }
    return Map.unmodifiable({
      for (final name in map._json.keys) name: map.object(name, build),
    });
  });

  /// A list of strings, each checked by [parse].
  List<T> strings<T>(
    String key,
    T Function(String text) parse, {
    int max = defaultMaxItems,
  }) => _list(key, max, (item, path) => _parse(_text(item, path), path, parse));

  List<T> _list<T>(
    String key,
    int max,
    T Function(Object? item, String path) readItem,
  ) {
    final path = _at(key);
    final items = _as<List<Object?>>(_take(key), path, 'a list');
    if (items.length > max) {
      throw JsonReadException(path, 'more than $max items');
    }
    return List.unmodifiable([
      for (var i = 0; i < items.length; i++) readItem(items[i], '$path[$i]'),
    ]);
  }

  String _at(String key) => '$_path.$key';

  Object? _take(String key) {
    if (!_json.containsKey(key)) {
      throw JsonReadException(_at(key), 'missing field');
    }
    _used.add(key);
    return _json[key];
  }

  static T _as<T>(Object? value, String path, String expected) =>
      value is T ? value : throw JsonReadException(path, 'expected $expected');

  static String _text(Object? value, String path) {
    final text = _as<String>(value, path, 'a string');
    if (!isNfc(text)) throw JsonReadException(path, 'not in Unicode NFC');
    return text;
  }

  static T _parse<T>(String text, String path, T Function(String) parse) {
    try {
      return parse(text);
    } on FormatException catch (error) {
      throw JsonReadException(path, error.message);
    }
  }
}
