import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../synthesis/weather_renderer.dart';

/// How the Judge reads one kind of payload without knowing its type.
///
/// Each agent adds a view for its own result type, next to its renderer.
abstract interface class PayloadView {
  bool handles(Object payload);

  /// The exact whole-number value of [field], or null if the producer did not
  /// report it.
  int? field(Object payload, String field);

  /// The unit a bound value for [field] must carry.
  String? unit(String field);

  /// The time span the payload describes, or null if it has none.
  ({DateTime start, DateTime end})? window(Object payload);
}

class WeatherPayloadView implements PayloadView {
  const WeatherPayloadView();

  @override
  bool handles(Object payload) => payload is WeatherForecast;

  @override
  int? field(Object payload, String field) {
    final forecast = payload as WeatherForecast;
    final reading = forecast.observation;
    return switch (field) {
      'rainTenthsMm' => forecast.rainTenthsMm,
      'minTenthsC' => forecast.minTenthsC,
      'maxTenthsC' => forecast.maxTenthsC,
      'temperatureTenthsC' => reading?.temperatureTenthsC,
      'humidityPercent' => reading?.humidityPercent,
      'rainLastHourTenthsMm' => reading?.rainLastHourTenthsMm,
      _ => null,
    };
  }

  @override
  String? unit(String field) => switch (field) {
    'rainTenthsMm' || 'rainLastHourTenthsMm' => tenthsMm,
    'minTenthsC' || 'maxTenthsC' || 'temperatureTenthsC' => tenthsC,
    'humidityPercent' => percent,
    _ => null,
  };

  @override
  ({DateTime start, DateTime end})? window(Object payload) {
    final forecast = payload as WeatherForecast;
    return (start: forecast.dayStartUtc, end: forecast.dayEndUtc);
  }
}
