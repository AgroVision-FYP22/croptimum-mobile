import '../agents/operation_spec.dart';

/// Value type names used by the weather operation.
const locationValueType = ValueType('Location');
const dateValueType = ValueType('Date');
const forecastValueType = ValueType('Forecast');

/// A position from the phone's GPS.
class GeoLocation {
  GeoLocation({required this.latitude, required this.longitude}) {
    if (!latitude.isFinite || latitude < -90 || latitude > 90) {
      throw ArgumentError.value(latitude, 'latitude');
    }
    if (!longitude.isFinite || longitude < -180 || longitude > 180) {
      throw ArgumentError.value(longitude, 'longitude');
    }
  }

  final double latitude;
  final double longitude;

  /// The same position rounded to [decimals] places. Two places is about one
  /// kilometre, which is finer than a weather model grid and avoids sending an
  /// exact field position to a provider.
  GeoLocation rounded({int decimals = 2}) => GeoLocation(
    latitude: double.parse(latitude.toStringAsFixed(decimals)),
    longitude: double.parse(longitude.toStringAsFixed(decimals)),
  );

  @override
  bool operator ==(Object other) =>
      other is GeoLocation &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() => 'GeoLocation($latitude, $longitude)';
}

/// A reading from a weather sensor, such as an IoT station in or near a field.
///
/// A null value means the sensor did not report it. It is never zero.
class WeatherObservation {
  WeatherObservation({
    required this.stationId,
    required this.observedAt,
    this.temperatureTenthsC,
    this.humidityPercent,
    this.rainLastHourTenthsMm,
  }) {
    if (stationId.isEmpty) throw ArgumentError.value(stationId, 'stationId');
    if (!observedAt.isUtc) {
      throw ArgumentError.value(observedAt, 'observedAt', 'must be UTC');
    }
    final humidity = humidityPercent;
    if (humidity != null && (humidity < 0 || humidity > 100)) {
      throw ArgumentError.value(humidity, 'humidityPercent');
    }
    final rain = rainLastHourTenthsMm;
    if (rain != null && rain < 0) {
      throw ArgumentError.value(rain, 'rainLastHourTenthsMm');
    }
  }

  final String stationId;
  final DateTime observedAt;

  /// Air temperature in tenths of a degree Celsius (`253` is 25.3 C).
  final int? temperatureTenthsC;
  final int? humidityPercent;

  /// Rain over the last hour in tenths of a millimetre.
  final int? rainLastHourTenthsMm;

  /// A form with one spelling, for hashing and storage.
  Map<String, Object?> toCanonical() => {
    'stationId': stationId,
    'observedAtMs': observedAt.millisecondsSinceEpoch,
    'temperatureTenthsC': ?temperatureTenthsC,
    'humidityPercent': ?humidityPercent,
    'rainLastHourTenthsMm': ?rainLastHourTenthsMm,
  };

  @override
  bool operator ==(Object other) =>
      other is WeatherObservation &&
      other.stationId == stationId &&
      other.observedAt == observedAt &&
      other.temperatureTenthsC == temperatureTenthsC &&
      other.humidityPercent == humidityPercent &&
      other.rainLastHourTenthsMm == rainLastHourTenthsMm;

  @override
  int get hashCode => Object.hash(
    stationId,
    observedAt,
    temperatureTenthsC,
    humidityPercent,
    rainLastHourTenthsMm,
  );
}

/// One day's forecast for a location, in the payload of a `Forecast` result.
///
/// Numbers are whole tenths so that comparing and hashing are exact. A null
/// value means the source did not give it. It is never zero: a null rain value
/// says nothing about whether it will rain.
class WeatherForecast {
  WeatherForecast({
    required this.date,
    required this.utcOffsetSeconds,
    this.rainTenthsMm,
    this.minTenthsC,
    this.maxTenthsC,
    this.observation,
  }) {
    if (!isLocalDate(date)) throw ArgumentError.value(date, 'date');
    if (utcOffsetSeconds.abs() > 18 * 3600) {
      throw ArgumentError.value(utcOffsetSeconds, 'utcOffsetSeconds');
    }
    final rain = rainTenthsMm;
    if (rain != null && rain < 0) {
      throw ArgumentError.value(rain, 'rainTenthsMm');
    }
    final low = minTenthsC;
    final high = maxTenthsC;
    if (low != null && high != null && low > high) {
      throw ArgumentError('minTenthsC is above maxTenthsC.');
    }
  }

  /// The day in the location's own calendar, as `YYYY-MM-DD`.
  final String date;

  /// The location's offset from UTC on that day.
  final int utcOffsetSeconds;

  /// Total rain over the day in tenths of a millimetre (`125` is 12.5 mm).
  final int? rainTenthsMm;

  /// Lowest and highest temperature in tenths of a degree Celsius.
  final int? minTenthsC;
  final int? maxTenthsC;

  /// The latest nearby sensor reading, when a sensor was available.
  final WeatherObservation? observation;

  /// The start of [date] as a UTC instant.
  DateTime get dayStartUtc =>
      DateTime.parse('${date}T00:00:00.000Z')
          .subtract(Duration(seconds: utcOffsetSeconds));

  /// The end of [date] as a UTC instant.
  DateTime get dayEndUtc => dayStartUtc.add(const Duration(days: 1));

  /// A form with one spelling, for hashing and storage.
  Map<String, Object?> toCanonical() => {
    'date': date,
    'utcOffsetSeconds': utcOffsetSeconds,
    'rainTenthsMm': ?rainTenthsMm,
    'minTenthsC': ?minTenthsC,
    'maxTenthsC': ?maxTenthsC,
    'observation': ?observation?.toCanonical(),
  };

  @override
  bool operator ==(Object other) =>
      other is WeatherForecast &&
      other.date == date &&
      other.utcOffsetSeconds == utcOffsetSeconds &&
      other.rainTenthsMm == rainTenthsMm &&
      other.minTenthsC == minTenthsC &&
      other.maxTenthsC == maxTenthsC &&
      other.observation == observation;

  @override
  int get hashCode => Object.hash(
    date,
    utcOffsetSeconds,
    rainTenthsMm,
    minTenthsC,
    maxTenthsC,
    observation,
  );
}

final _localDate = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

/// Whether [text] is a real calendar day written as `YYYY-MM-DD`.
bool isLocalDate(String text) {
  if (!_localDate.hasMatch(text)) return false;
  // DateTime.parse rolls 30 February over into March.
  return DateTime.parse('${text}T00:00:00.000Z')
      .toIso8601String()
      .startsWith(text);
}
