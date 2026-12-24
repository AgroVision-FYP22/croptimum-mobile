import 'dart:convert';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../app/turn_inputs/turn_location.dart';

/// A frozen weather service for the Milestone A fixture, so that Internet
/// availability cannot decide the result. Values never change; only the
/// date follows the request.
final class FrozenWeatherHttp {
  static const rainMillimetres = 3.2;
  static const maxCelsius = 30.4;
  static const minCelsius = 23.0;

  int forecastCalls = 0;

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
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
            'precipitation_sum': [rainMillimetres],
            'temperature_2m_max': [maxCelsius],
            'temperature_2m_min': [minCelsius],
          },
        }),
      ),
    );
  }
}

/// A phone that always reports one synthetic position (Kandy district).
final class FixedPhone implements PhoneLocationSource {
  FixedPhone(this._clock);

  final DateTime Function() _clock;

  @override
  Future<PhoneFix?> lastKnown() async => PhoneFix(
    location: GeoLocation(latitude: 7.2906, longitude: 80.6337),
    takenAt: _clock().subtract(const Duration(minutes: 5)),
  );
}

/// The date `days` ahead in Sri Lanka time, as `YYYY-MM-DD`.
String sriLankaDate(DateTime now, int days) {
  final local = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  final day = DateTime.utc(local.year, local.month, local.day + days);
  return '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
}
