import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';
import 'forecast_source.dart';
import 'http.dart';

/// Forecasts from the Open-Meteo web API, one call per day asked for.
///
/// The blended model has no single run time and the response carries none, so
/// the issue time is always null and the answer says the forecast time is
/// unknown. The fetch time is never used in its place.
class OpenMeteoForecastSource implements ForecastSource {
  OpenMeteoForecastSource({
    required this._get,
    DateTime Function()? clock,
    Uri? forecastUri,
    this.timeout = weatherSourceTimeout,
  }) : _clock = clock ?? DateTime.now,
       _forecastUri = forecastUri ?? openMeteoForecastUri;

  final HttpGet _get;
  final DateTime Function() _clock;
  final Uri _forecastUri;
  final Duration timeout;

  @override
  Future<SourceForecast> fetch(
    ForecastQuery query, {
    required DateTime deadline,
  }) async {
    final remaining = deadline.difference(_clock());
    if (remaining <= Duration.zero) {
      throw ForecastSourceException(
        TaskFailureCode.timeout,
        'The deadline passed before the request was sent.',
      );
    }
    final budget = remaining < timeout ? remaining : timeout;

    final uri = _forecastUri.replace(
      queryParameters: {
        'latitude': query.location.latitude.toString(),
        'longitude': query.location.longitude.toString(),
        'daily': 'precipitation_sum,temperature_2m_max,temperature_2m_min',
        'timezone': 'auto',
        'models': openMeteoModel,
        'start_date': query.date,
        'end_date': query.date,
      },
    );
    final response = await _send(uri, budget);
    _checkStatus(response);
    final retrievedAt = _clock().toUtc();
    return _parse(response, query, retrievedAt);
  }

  Future<HttpResponseData> _send(Uri uri, Duration limit) async {
    try {
      return await _get(uri, timeout: limit);
    } on TimeoutException {
      throw ForecastSourceException(
        TaskFailureCode.timeout,
        'The weather service did not answer in time.',
      );
    } on IOException {
      throw ForecastSourceException(
        TaskFailureCode.network,
        'The weather service could not be reached.',
      );
    }
  }

  void _checkStatus(HttpResponseData response) {
    final status = response.statusCode;
    if (status == 200) return;
    if (status == 429) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '');
      throw ForecastSourceException(
        TaskFailureCode.rateLimited,
        'The weather service is rate limiting requests.',
        retryAfter: seconds == null ? null : Duration(seconds: seconds),
      );
    }
    if (status == 400) {
      throw ForecastSourceException(
        TaskFailureCode.invalidInput,
        'The weather service rejected the request.',
      );
    }
    if (status >= 500 || status == 404) {
      throw ForecastSourceException(
        TaskFailureCode.unavailable,
        'The weather service is unavailable (HTTP $status).',
      );
    }
    throw ForecastSourceException(
      TaskFailureCode.badResult,
      'Unexpected HTTP status $status.',
    );
  }

  SourceForecast _parse(
    HttpResponseData response,
    ForecastQuery query,
    DateTime retrievedAt,
  ) {
    final root = _map(_decode(response.body), 'response');
    final daily = _map(root['daily'], 'daily');
    final units = _map(root['daily_units'], 'daily_units');
    final offset = root['utc_offset_seconds'];
    if (offset is! int) throw _bad('utc_offset_seconds is missing');

    final times = daily['time'];
    final index = times is List ? times.indexOf(query.date) : -1;
    if (index < 0) throw _bad('the requested day is not in the response');

    final rain = _tenths(daily, units, 'precipitation_sum', 'mm', index);
    if (rain != null && rain < 0) throw _bad('rain is negative');
    final high = _tenths(daily, units, 'temperature_2m_max', '°C', index);
    final low = _tenths(daily, units, 'temperature_2m_min', '°C', index);
    if (low != null && high != null && low > high) {
      throw _bad('the minimum is above the maximum');
    }

    final lat = root['latitude'];
    final lon = root['longitude'];
    GeoLocation? grid;
    if (lat is num && lon is num) {
      try {
        grid = GeoLocation(latitude: lat.toDouble(), longitude: lon.toDouble());
      } on ArgumentError {
        grid = null;
      }
    }

    try {
      return SourceForecast(
        date: query.date,
        utcOffsetSeconds: offset,
        rainTenthsMm: rain,
        minTenthsC: low,
        maxTenthsC: high,
        retrievedAt: retrievedAt,
        sourceId: openMeteoSourceId,
        sourceVersion: openMeteoModel,
        rawDigest: bytesDigest(response.body),
        gridLocation: grid,
      );
    } on ArgumentError {
      throw _bad('the response values are invalid');
    }
  }

  Object? _decode(List<int> body) {
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException {
      throw _bad('the response is not valid JSON');
    }
  }

  Map<String, Object?> _map(Object? value, String name) {
    if (value is Map<String, Object?>) return value;
    throw _bad('$name is missing or malformed');
  }

  int? _tenths(
    Map<String, Object?> daily,
    Map<String, Object?> units,
    String name,
    String unit,
    int index,
  ) {
    if (units[name] != unit) throw _bad('$name is not in $unit');
    final column = daily[name];
    if (column is! List || index >= column.length) {
      throw _bad('$name is missing');
    }
    final value = column[index];
    if (value == null) return null;
    if (value is! num || !value.isFinite) throw _bad('$name is not a number');
    return (value * 10).round();
  }

  ForecastSourceException _bad(String detail) =>
      ForecastSourceException(TaskFailureCode.badResult, detail);
}
