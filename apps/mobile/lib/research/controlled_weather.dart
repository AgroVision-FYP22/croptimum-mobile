import 'dart:convert';

import 'package:croptimum_agents/croptimum_agents.dart';

/// Serves a pinned forecast from a versioned evidence file in place of the
/// live provider, in the Open-Meteo shape the Weather specialist parses, so
/// provider availability cannot change a controlled comparison.
///
/// [evidence] is the decoded `weather-controlled-vN.json`; [responseKey] picks
/// one pinned response. Calls and timings are counted, never the location.
final class ControlledWeatherHttp {
  ControlledWeatherHttp(Map<String, Object?> evidence, String responseKey)
    : version = evidence['version']! as String,
      _daily =
          ((evidence['responses']! as Map<String, Object?>)[responseKey]!
                  as Map<String, Object?>)['daily']!
              as Map<String, Object?>;

  final String version;
  final Map<String, Object?> _daily;
  int forecastCalls = 0;

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    if (uri.path.contains('/data/')) {
      return HttpResponseData(
        statusCode: 200,
        body: utf8.encode(
          jsonEncode({
            'last_run_availability_time':
                DateTime.now()
                    .subtract(const Duration(hours: 3))
                    .millisecondsSinceEpoch ~/
                1000,
          }),
        ),
      );
    }
    forecastCalls++;
    final date = uri.queryParameters['start_date']!;
    return HttpResponseData(
      statusCode: 200,
      body: utf8.encode(
        jsonEncode({
          'latitude': 7.0,
          'longitude': 80.0,
          'utc_offset_seconds': 19800,
          'daily_units': {
            'time': 'iso8601',
            'precipitation_sum': 'mm',
            'temperature_2m_max': '°C',
            'temperature_2m_min': '°C',
          },
          'daily': {
            'time': [date],
            'precipitation_sum': [_daily['rainMm']],
            'temperature_2m_max': [_daily['maxTempC']],
            'temperature_2m_min': [_daily['minTempC']],
          },
        }),
      ),
    );
  }
}
