import '../common/local_date.dart';
import '../tasks/values/forecast.dart';
import '../tasks/values/geo_point.dart';
import '../tasks/values/local_date_value.dart';
import '../tasks/values/typed_value.dart';
import 'json_reader.dart';

/// Reads and writes one kind of [TypedValue].
final class PayloadCodec<T extends TypedValue> {
  PayloadCodec({
    required this.type,
    required this._read,
    required this._toJson,
  });

  final String type;
  final T Function(JsonReader reader) _read;
  final Map<String, Object?> Function(T value) _toJson;

  T decode(JsonReader reader) => _read(reader);

  Map<String, Object?> encode(TypedValue value) => _toJson(value as T);
}

/// The kinds of value a message may carry, as `{"type": ..., "value": {...}}`.
///
/// An agent that adds a result type registers its codec here at startup.
final class PayloadRegistry {
  /// Throws [ArgumentError] if two codecs share a type name.
  PayloadRegistry(Iterable<PayloadCodec<TypedValue>> codecs)
    : _codecs = {for (final codec in codecs) codec.type: codec} {
    if (_codecs.length != codecs.length) {
      throw ArgumentError('two payload codecs share a type name');
    }
  }

  /// The values defined in this package.
  static final List<PayloadCodec<TypedValue>> builtIn = [
    PayloadCodec<TextValue>(
      type: TextValue.typeName,
      read: (r) => TextValue(r.string('text')),
      toJson: (value) => {'text': value.text},
    ),
    PayloadCodec<LocalDateValue>(
      type: LocalDateValue.typeName,
      read: (r) => LocalDateValue(r.parsed('date', LocalDate.parse)),
      toJson: (value) => {'date': value.date.toString()},
    ),
    PayloadCodec<GeoPoint>(
      type: GeoPoint.typeName,
      read: (r) => GeoPoint(
        latE6: r.integer('latE6'),
        lonE6: r.integer('lonE6'),
        zone: r.string('zone'),
      ),
      toJson: (point) => {
        'latE6': point.latE6,
        'lonE6': point.lonE6,
        'zone': point.zone,
      },
    ),
    PayloadCodec<Forecast>(
      type: Forecast.typeName,
      read: (r) => Forecast(
        date: r.parsed('date', LocalDate.parse),
        zone: r.string('zone'),
        rainMm: r.optional('rainMm', r.decimal),
        lowC: r.optional('lowC', r.decimal),
        highC: r.optional('highC', r.decimal),
      ),
      toJson: (forecast) => {
        'date': forecast.date.toString(),
        'zone': forecast.zone,
        'rainMm': ?forecast.rainMm?.toString(),
        'lowC': ?forecast.lowC?.toString(),
        'highC': ?forecast.highC?.toString(),
      },
    ),
  ];

  final Map<String, PayloadCodec<TypedValue>> _codecs;

  /// Throws [ArgumentError] for a value with no registered codec.
  Map<String, Object?> toJson(TypedValue value) {
    final codec = _codecs[value.type];
    if (codec == null) {
      throw ArgumentError.value(value.type, 'type', 'has no codec');
    }
    return {'type': value.type, 'value': codec.encode(value)};
  }

  TypedValue read(JsonReader reader) {
    final codec = reader.choice('type', _codecs);
    return reader.object('value', codec.decode);
  }
}
