import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The moment every weather test treats as "now".
final testNow = DateTime.utc(2026, 12, 18, 12);

/// A body in the shape Open-Meteo returned on 18 December 2026.
List<int> openMeteoBody({
  String date = '2026-12-19',
  Object? rain = 3.2,
  Object? high = 30.4,
  Object? low = 23.0,
  String rainUnit = 'mm',
  String tempUnit = '°C',
  int offset = 19800,
  bool includeDate = true,
}) => utf8.encode(
  jsonEncode({
    'latitude': 7.0,
    'longitude': 80.0,
    'generationtime_ms': 0.04,
    'utc_offset_seconds': offset,
    'timezone': 'Asia/Colombo',
    'daily_units': {
      'time': 'iso8601',
      'precipitation_sum': rainUnit,
      'temperature_2m_max': tempUnit,
      'temperature_2m_min': tempUnit,
    },
    'daily': {
      'time': [if (includeDate) date],
      'precipitation_sum': [rain],
      'temperature_2m_max': [high],
      'temperature_2m_min': [low],
    },
  }),
);

/// Answers the forecast URL and records every call.
class FakeHttp {
  FakeHttp({HttpResponseData? forecast, this.forecastError})
    : forecast =
          forecast ?? HttpResponseData(statusCode: 200, body: openMeteoBody());

  HttpResponseData forecast;
  Object? forecastError;
  final List<Uri> calls = [];

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    calls.add(uri);
    if (forecastError case final error?) throw error;
    return forecast;
  }
}

/// Open-Meteo's values from a provider that also states its run time, which
/// the freshness rules must keep supporting.
class TimedForecastSource implements ForecastSource {
  TimedForecastSource(this._inner, this._issuedAt);

  final ForecastSource _inner;
  final DateTime _issuedAt;

  @override
  Future<SourceForecast> fetch(
    ForecastQuery query, {
    required DateTime deadline,
  }) async {
    final day = await _inner.fetch(query, deadline: deadline);
    return SourceForecast(
      date: day.date,
      utcOffsetSeconds: day.utcOffsetSeconds,
      rainTenthsMm: day.rainTenthsMm,
      minTenthsC: day.minTenthsC,
      maxTenthsC: day.maxTenthsC,
      issuedAt: _issuedAt,
      retrievedAt: day.retrievedAt,
      sourceId: day.sourceId,
      sourceVersion: day.sourceVersion,
      rawDigest: day.rawDigest,
      gridLocation: day.gridLocation,
    );
  }
}

HttpResponseData ok(List<int> body) =>
    HttpResponseData(statusCode: 200, body: body);

HttpResponseData status(int code, {Map<String, String> headers = const {}}) =>
    HttpResponseData(statusCode: code, body: const [], headers: headers);

SocketException get socketError => const SocketException('no route');

TimeoutException get timeoutError => TimeoutException('slow');

/// A request for `weather.forecast`.
TaskInvocation weatherRequest({
  GeoLocation? location,
  String date = '2026-12-19',
  DateTime? deadline,
  Future<void>? cancellation,
  Map<String, TypedValue>? inputs,
  String operation = 'weather.forecast',
  String taskId = 't1',
}) => TaskInvocation(
  correlation: TaskCorrelation(
    turnId: 'turn-1',
    revision: 1,
    taskId: taskId,
    invocationId: 'invocation-1',
    requestId: 'request-1',
    attempt: 1,
    operationId: OperationId(operation),
    implementationId: weatherForecastImplementationId,
    site: ExecutionSite.local,
    inputDigest: 'input-digest',
    contractVersion: 1,
    policyVersion: 'policy-1',
  ),
  inputs:
      inputs ??
      {
        weatherLocationPort: TypedValue(
          type: locationValueType,
          value:
              location ?? GeoLocation(latitude: 7.290612, longitude: 80.633748),
        ),
        weatherDatePort: TypedValue(type: dateValueType, value: date),
      },
  reads: [
    ConsumedInputVersion(key: 'location', version: 1, digest: 'location-1'),
  ],
  deadline: deadline ?? testNow.add(const Duration(seconds: 60)),
  locale: 'en-LK',
  cancellation: cancellation ?? Completer<void>().future,
);

/// A worker wired to [http], with the clock fixed at [testNow].
///
/// The issue time is unknown, as in the app, unless [runAge] says how long
/// before [testNow] the provider published its run.
WeatherForecastWorker workerFor(
  FakeHttp http, {
  List<ObservationSource> sensors = const [],
  Duration? runAge,
}) => WeatherForecastWorker(
  forecastSource: _source(http, runAge),
  observationSources: sensors,
  clock: () => testNow,
);

ForecastSource _source(FakeHttp http, Duration? runAge) {
  final source = OpenMeteoForecastSource(get: http.get, clock: () => testNow);
  return runAge == null
      ? source
      : TimedForecastSource(source, testNow.subtract(runAge));
}
