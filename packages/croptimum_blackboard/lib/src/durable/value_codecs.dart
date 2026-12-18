import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'errors.dart';

/// Stores one kind of task value.
///
/// `TypedValue.value` can be any object, so each value type needs a codec to be
/// written to disk. An agent registers one for its own result type.
abstract interface class ValueCodec {
  ValueType get type;

  /// A JSON-compatible form of [value]. Throws [ArgumentError] for a value of
  /// the wrong class.
  Object? encode(Object value);

  Object decode(Object? json);
}

/// Values that are plain text, such as dates and crop names.
class TextValueCodec implements ValueCodec {
  const TextValueCodec(this.type);

  @override
  final ValueType type;

  @override
  Object? encode(Object value) {
    if (value is! String) throw ArgumentError('${type.value} must be text.');
    return value;
  }

  @override
  Object decode(Object? json) {
    if (json is! String) throw const FormatException('expected text');
    return json;
  }
}

class LocationValueCodec implements ValueCodec {
  const LocationValueCodec();

  @override
  ValueType get type => locationValueType;

  @override
  Object? encode(Object value) {
    if (value is! GeoLocation) throw ArgumentError('Expected a GeoLocation.');
    return {'lat': value.latitude, 'lon': value.longitude};
  }

  @override
  Object decode(Object? json) {
    final map = json as Map<String, Object?>;
    return GeoLocation(
      latitude: (map['lat'] as num).toDouble(),
      longitude: (map['lon'] as num).toDouble(),
    );
  }
}

class ForecastValueCodec implements ValueCodec {
  const ForecastValueCodec();

  @override
  ValueType get type => forecastValueType;

  @override
  Object? encode(Object value) {
    if (value is! WeatherForecast) {
      throw ArgumentError('Expected a WeatherForecast.');
    }
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) {
    final map = json as Map<String, Object?>;
    final reading = map['observation'] as Map<String, Object?>?;
    return WeatherForecast(
      date: map['date'] as String,
      utcOffsetSeconds: map['utcOffsetSeconds'] as int,
      rainTenthsMm: map['rainTenthsMm'] as int?,
      minTenthsC: map['minTenthsC'] as int?,
      maxTenthsC: map['maxTenthsC'] as int?,
      observation: reading == null
          ? null
          : WeatherObservation(
              stationId: reading['stationId'] as String,
              observedAt: DateTime.fromMillisecondsSinceEpoch(
                reading['observedAtMs'] as int,
                isUtc: true,
              ),
              temperatureTenthsC: reading['temperatureTenthsC'] as int?,
              humidityPercent: reading['humidityPercent'] as int?,
              rainLastHourTenthsMm: reading['rainLastHourTenthsMm'] as int?,
            ),
    );
  }
}

/// The value types the store can write.
class ValueCodecs {
  ValueCodecs(Iterable<ValueCodec> codecs)
    : _byType = {for (final codec in codecs) codec.type.value: codec} {
    if (_byType.length != codecs.length) {
      throw ArgumentError('Two codecs share a value type.');
    }
  }

  /// The types known today: dates, crops and advice as text, locations and
  /// weather forecasts. Add the codec of any new agent's result type.
  factory ValueCodecs.standard({Iterable<ValueCodec> extra = const []}) =>
      ValueCodecs([
        const TextValueCodec(dateValueType),
        const TextValueCodec(ValueType('Crop')),
        const TextValueCodec(ValueType('Advice')),
        const LocationValueCodec(),
        const ForecastValueCodec(),
        ...extra,
      ]);

  final Map<String, ValueCodec> _byType;

  /// Throws [UnregisteredValueTypeException] for an unknown type.
  Map<String, Object?> encode(TypedValue value) {
    final codec = _byType[value.type.value];
    if (codec == null) throw UnregisteredValueTypeException(value.type.value);
    return {'type': value.type.value, 'value': codec.encode(value.value)};
  }

  TypedValue decode(Map<String, Object?> json) {
    final name = json['type'] as String;
    final codec = _byType[name];
    if (codec == null) throw UnregisteredValueTypeException(name);
    return TypedValue(
      type: ValueType(name),
      value: codec.decode(json['value']),
    );
  }
}
