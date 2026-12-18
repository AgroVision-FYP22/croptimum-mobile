import 'package:croptimum_contracts/croptimum_contracts.dart';

/// A source of real-time readings, such as an IoT weather station in or near a
/// field.
///
/// This is how sensors join the weather agent. Implement it for a transport
/// (MQTT, Bluetooth, a local gateway), pass it to `WeatherForecastWorker`, and
/// nothing else changes: the result gains an `observation` and an extra
/// evidence record, and the Synthesizer and Judge already handle both.
///
/// Reading rules for implementers:
/// - Report values in tenths (`253` is 25.3 C) and leave a value null when the
///   sensor did not report it. Never report zero for a missing value.
/// - Use the time the sensor measured, in UTC, as `observedAt`.
/// - Decide which station counts as near [location]; return null if none does.
abstract interface class ObservationSource {
  /// The newest reading near [location] that is no older than [maxAge] at
  /// [now], or null.
  Future<WeatherObservation?> latest(
    GeoLocation location, {
    required Duration maxAge,
    required DateTime now,
  });
}

/// Readings held in memory. Used by tests and by a development build until a
/// real sensor transport exists.
class InMemoryObservationSource implements ObservationSource {
  final List<WeatherObservation> _readings = [];

  /// Stores a reading. It is returned for every location.
  void report(WeatherObservation reading) => _readings.add(reading);

  @override
  Future<WeatherObservation?> latest(
    GeoLocation location, {
    required Duration maxAge,
    required DateTime now,
  }) async {
    WeatherObservation? newest;
    for (final reading in _readings) {
      if (now.difference(reading.observedAt) > maxAge) continue;
      if (reading.observedAt.isAfter(now)) continue;
      if (newest == null || reading.observedAt.isAfter(newest.observedAt)) {
        newest = reading;
      }
    }
    return newest;
  }
}
