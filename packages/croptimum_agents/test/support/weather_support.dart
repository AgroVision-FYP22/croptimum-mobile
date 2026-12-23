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

/// Model metadata, with the run published [age] before [testNow].
List<int> metaBody({Duration age = const Duration(hours: 3)}) => utf8.encode(
  jsonEncode({
    'last_run_availability_time':
        testNow.subtract(age).millisecondsSinceEpoch ~/ 1000,
    'update_interval_seconds': 21600,
  }),
);

/// Answers the forecast and metadata URLs and records every call.
class FakeHttp {
  FakeHttp({
    HttpResponseData? forecast,
    HttpResponseData? meta,
    this.forecastError,
    this.metaError,
  }) : forecast =
           forecast ?? HttpResponseData(statusCode: 200, body: openMeteoBody()),
       meta = meta ?? HttpResponseData(statusCode: 200, body: metaBody());

  HttpResponseData forecast;
  HttpResponseData meta;
  Object? forecastError;
  Object? metaError;
  final List<Uri> calls = [];

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    calls.add(uri);
    final isMeta = uri.path.contains('/data/');
    final error = isMeta ? metaError : forecastError;
    if (error != null) throw error;
    return isMeta ? meta : forecast;
  }

  List<Uri> get forecastCalls =>
      calls.where((uri) => !uri.path.contains('/data/')).toList();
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
WeatherForecastWorker workerFor(
  FakeHttp http, {
  List<ObservationSource> sensors = const [],
}) => WeatherForecastWorker(
  forecastSource: OpenMeteoForecastSource(get: http.get, clock: () => testNow),
  observationSources: sensors,
  clock: () => testNow,
);
