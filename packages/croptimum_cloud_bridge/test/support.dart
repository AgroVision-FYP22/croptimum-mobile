import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

final now = DateTime.utc(2026, 12, 25, 6, 30);
const token = 'test-token';

Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name.json').readAsStringSync())
        as Map<String, Object?>;

/// One recorded request.
typedef Sent = ({
  String method,
  Uri uri,
  Map<String, String> headers,
  List<int> body,
  Duration timeout,
});

typedef Step = FutureOr<HttpReply> Function(Sent request);

/// Answers each request with the next step, repeating the last one.
class FakeTransport {
  FakeTransport(this.steps);

  final List<Step> steps;
  final List<Sent> sent = [];

  Future<HttpReply> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    Future<void>? cancel,
  }) async {
    final request = (
      method: method,
      uri: uri,
      headers: headers,
      body: List<int>.of(body),
      timeout: timeout,
    );
    sent.add(request);
    return steps[(sent.length - 1).clamp(0, steps.length - 1)](request);
  }
}

HttpReply reply(
  Object? body, {
  int status = 200,
  Map<String, String> headers = const {},
}) => HttpReply(
  statusCode: status,
  body: utf8.encode(body is String ? body : jsonEncode(body)),
  headers: headers,
);

class FakeTokens implements AccessTokenSource {
  FakeTokens({this.current = token, this.next = 'new-test-token'});

  String? current;
  String? next;
  final List<String> rejected = [];

  @override
  Future<String?> accessToken() async => current;

  @override
  Future<String?> refreshAfterRejection(String rejectedToken) async {
    rejected.add(rejectedToken);
    return next;
  }
}

class LocationCodec implements ValueCodec {
  const LocationCodec();

  @override
  ValueType get type => locationValueType;

  @override
  Object? encode(Object value) {
    final location = value as GeoLocation;
    return {'lat': location.latitude, 'lon': location.longitude};
  }

  @override
  Object decode(Object? json) => throw UnimplementedError();
}

class ForecastCodec implements ValueCodec {
  const ForecastCodec();

  @override
  ValueType get type => forecastValueType;

  @override
  Object? encode(Object value) => throw UnimplementedError();

  @override
  Object decode(Object? json) {
    final map = json as Map<String, Object?>;
    return WeatherForecast(
      date: map['date'] as String,
      utcOffsetSeconds: map['utcOffsetSeconds'] as int,
      rainTenthsMm: map['rainTenthsMm'] as int?,
      minTenthsC: map['minTenthsC'] as int?,
      maxTenthsC: map['maxTenthsC'] as int?,
    );
  }
}

/// Stands in for a payload the bridge only has to carry.
class MapCodec implements ValueCodec {
  const MapCodec(this.type);

  @override
  final ValueType type;

  @override
  Object? encode(Object value) => value;

  @override
  Object decode(Object? json) => json as Map<String, Object?>;
}

CloudTaskRunner runner(
  FakeTransport transport, {
  FakeTokens? tokens,
  PhotoLoader? photos,
  DateTime Function()? clock,
  void Function()? onConsentRequired,
}) => CloudTaskRunner(
  transport: transport.send,
  baseAddress: Uri.parse('https://cloud.example.test'),
  tokens: tokens ?? FakeTokens(),
  codecs: const [
    LocationCodec(),
    ForecastCodec(),
    MapCodec(ValueType('SoilFinding')),
  ],
  implementationVersion: 'edge-1',
  photos: photos,
  onConsentRequired: onConsentRequired,
  clock: clock ?? () => now,
);

/// The task of the server's request fixture, with any other inputs.
TaskInvocation task({
  String op = 'weather.forecast',
  String taskId = 't1',
  Map<String, TypedValue>? inputs,
  Duration within = const Duration(seconds: 20),
  Future<void>? cancellation,
}) => TaskInvocation(
  correlation: TaskCorrelation(
    turnId: 'turn-1',
    revision: 1,
    taskId: taskId,
    invocationId: 'inv-1',
    requestId: 'req-$taskId',
    attempt: 1,
    operationId: OperationId(op),
    implementationId: '$op.cloud',
    site: ExecutionSite.cloud,
    inputDigest: 'digest',
    contractVersion: 1,
    policyVersion: 'p1',
  ),
  inputs:
      inputs ??
      {
        'location': TypedValue(
          type: locationValueType,
          value: GeoLocation(latitude: 7.29061, longitude: 80.63372),
        ),
        'date': const TypedValue(type: dateValueType, value: '2026-12-26'),
      },
  reads: [ConsumedInputVersion(key: 'date', version: 1, digest: 'd')],
  deadline: now.add(within),
  locale: 'en-LK',
  cancellation: cancellation ?? Completer<void>().future,
);

/// A failed reply to [task] with the given wire code.
Map<String, Object?> failedReply(String code, {int? retryAfterMs}) => {
  ...fixture('task-result.failed'),
  'status': code == 'cancelled' ? 'cancelled' : 'failed',
  'error': {'code': code, 'retryAfterMs': ?retryAfterMs},
};

Map<String, Object?> bodyJson(Sent sent) =>
    jsonDecode(utf8.decode(sent.body)) as Map<String, Object?>;

Uint8List ascii8(String text) => Uint8List.fromList(latin1.encode(text));
