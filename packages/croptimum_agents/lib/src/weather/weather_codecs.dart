import 'package:croptimum_contracts/croptimum_contracts.dart';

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

/// The codecs for the values the weather operation takes and returns.
const weatherValueCodecs = <ValueCodec>[
  LocationValueCodec(),
  ForecastValueCodec(),
];
