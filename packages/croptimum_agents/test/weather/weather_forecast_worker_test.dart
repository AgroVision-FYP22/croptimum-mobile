import 'dart:async';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/weather_support.dart';

void main() {
  WeatherForecast payload(TaskResult result) =>
      result.payload!.value as WeatherForecast;

  group('a successful forecast', () {
    late TaskResult result;
    late FakeHttp http;

    setUp(() async {
      http = FakeHttp();
      result = await workerFor(http).run(weatherRequest());
    });

    test('carries the typed payload, digest and request context', () {
      final day = payload(result);

      expect(result.status, TaskResultStatus.succeeded);
      expect(result.payload!.type, forecastValueType);
      expect(day.date, '2026-12-19');
      expect(day.rainTenthsMm, 32);
      expect(day.minTenthsC, 230);
      expect(day.maxTenthsC, 304);
      expect(day.utcOffsetSeconds, 19800);
      expect(result.outputDigest, canonicalDigest(day.toCanonical()));
      expect(result.reads, hasLength(1));
      expect(result.gaps, isEmpty);
      expect(result.correlation.requestId, 'request-1');
    });

    test('cites its source with an issue time, window and freshness', () {
      final evidence = result.evidence.single;

      expect(evidence.id, forecastEvidenceId);
      expect(evidence.kind, EvidenceKind.forecast);
      expect(evidence.taskId, 't1');
      expect(evidence.issuedAt, testNow.subtract(const Duration(hours: 3)));
      expect(evidence.retrievedAt, testNow);
      expect(evidence.validFrom, DateTime.utc(2026, 12, 18, 18, 30));
      expect(evidence.validUntil, DateTime.utc(2026, 12, 19, 18, 30));
      expect(evidence.freshness, EvidenceFreshness.current);
      expect(evidence.uncertainty, uncertaintyGridCell);
      expect(evidence.region, '7.0,80.0');
      expect(evidence.sha256, hasLength(64));
    });

    test('sends only coordinates rounded to about a kilometre', () {
      final params = http.forecastCalls.single.queryParameters;

      expect(params['latitude'], '7.29');
      expect(params['longitude'], '80.63');
    });
  });

  group('freshness', () {
    test('an older run is dated, not current', () async {
      final http = FakeHttp(meta: ok(metaBody(age: const Duration(hours: 10))));

      final result = await workerFor(http).run(weatherRequest());

      expect(result.evidence.single.freshness, EvidenceFreshness.dated);
    });

    test(
      'a missing run time is unknown, and the result still succeeds',
      () async {
        final http = FakeHttp(metaError: socketError);

        final result = await workerFor(http).run(weatherRequest());

        expect(result.status, TaskResultStatus.succeeded);
        expect(result.evidence.single.issuedAt, isNull);
        expect(result.evidence.single.freshness, EvidenceFreshness.unknown);
      },
    );
  });

  group('missing values', () {
    test(
      'missing rain gives a partial result with a gap, never zero',
      () async {
        final http = FakeHttp(forecast: ok(openMeteoBody(rain: null)));

        final result = await workerFor(http).run(weatherRequest());

        expect(result.status, TaskResultStatus.partial);
        expect(result.gaps, [gapRainNotReported]);
        expect(payload(result).rainTenthsMm, isNull);
      },
    );

    test('missing temperature is its own gap', () async {
      final http = FakeHttp(forecast: ok(openMeteoBody(high: null)));

      final result = await workerFor(http).run(weatherRequest());

      expect(result.status, TaskResultStatus.partial);
      expect(result.gaps, [gapTemperatureNotReported]);
    });
  });

  group('failures are reported, never hidden', () {
    Future<TaskResult> failing(FakeHttp http) =>
        workerFor(http).run(weatherRequest());

    test('no network', () async {
      final result = await failing(FakeHttp(forecastError: socketError));

      expect(result.status, TaskResultStatus.failed);
      expect(result.payload, isNull);
      expect(result.failure!.code, TaskFailureCode.network);
      expect(result.failure!.retryable, isTrue);
      expect(result.gaps, [gapForecastUnavailable]);
    });

    test('rate limiting keeps the delay', () async {
      final result = await failing(
        FakeHttp(forecast: status(429, headers: {'retry-after': '12'})),
      );

      expect(result.failure!.code, TaskFailureCode.rateLimited);
      expect(result.failure!.retryAfter, const Duration(seconds: 12));
    });

    test('an unusable response is not retryable', () async {
      final result = await failing(
        FakeHttp(forecast: ok(openMeteoBody(rainUnit: 'inch'))),
      );

      expect(result.failure!.code, TaskFailureCode.badResult);
      expect(result.failure!.retryable, isFalse);
    });
  });

  group('input checks', () {
    Future<TaskResult> run(TaskRequest request) =>
        workerFor(FakeHttp()).run(request);

    test('another operation is unsupported', () async {
      final result = await run(weatherRequest(operation: 'soil.assess'));

      expect(result.failure!.code, TaskFailureCode.unsupported);
    });

    test('a missing or mistyped input is invalid', () async {
      final noLocation = await run(
        weatherRequest(
          inputs: {
            weatherDatePort: const TypedValue(
              type: dateValueType,
              value: '2026-12-19',
            ),
          },
        ),
      );
      final wrongType = await run(
        weatherRequest(
          inputs: {
            weatherLocationPort: const TypedValue(
              type: locationValueType,
              value: 'Colombo',
            ),
            weatherDatePort: const TypedValue(
              type: dateValueType,
              value: '2026-12-19',
            ),
          },
        ),
      );
      final badDate = await run(weatherRequest(date: '19-12-2026'));

      for (final result in [noLocation, wrongType, badDate]) {
        expect(result.failure!.code, TaskFailureCode.invalidInput);
      }
    });

    test('days outside the forecast horizon are unsupported', () async {
      for (final date in ['2026-12-10', '2027-01-10']) {
        final result = await run(weatherRequest(date: date));

        expect(result.failure!.code, TaskFailureCode.unsupported, reason: date);
      }
    });

    test('any place on Earth is accepted', () async {
      final http = FakeHttp();

      final result = await workerFor(http).run(
        weatherRequest(
          location: GeoLocation(latitude: -33.8688, longitude: 151.2093),
        ),
      );

      expect(result.status, TaskResultStatus.succeeded);
      expect(http.forecastCalls.single.queryParameters['latitude'], '-33.87');
    });

    test('an expired deadline never calls the provider', () async {
      final http = FakeHttp();

      final result = await workerFor(http)
          .run(weatherRequest(deadline: testNow));

      expect(result.failure!.code, TaskFailureCode.timeout);
      expect(http.calls, isEmpty);
    });
  });

  test('cancellation returns a cancelled result', () async {
    final cancel = Completer<void>();
    final slow = _NeverSource();
    final worker = WeatherForecastWorker(
      forecastSource: slow,
      clock: () => testNow,
    );

    final running = worker.run(weatherRequest(cancellation: cancel.future));
    cancel.complete();
    final result = await running;

    expect(result.status, TaskResultStatus.cancelled);
    expect(result.failure!.code, TaskFailureCode.cancelled);
  });

  group('sensors', () {
    final reading = WeatherObservation(
      stationId: 'field-7',
      observedAt: testNow.subtract(const Duration(minutes: 5)),
      temperatureTenthsC: 281,
      humidityPercent: 74,
    );

    test('a fresh reading is attached with its own evidence', () async {
      final sensor = InMemoryObservationSource()..report(reading);

      final result = await workerFor(
        FakeHttp(),
        sensors: [sensor],
      ).run(weatherRequest());

      expect(payload(result).observation, reading);
      expect(result.evidence.map((e) => e.id), [
        forecastEvidenceId,
        observationEvidenceId,
      ]);
      final evidence = result.evidence.last;
      expect(evidence.kind, EvidenceKind.observation);
      expect(evidence.issuedAt, reading.observedAt);
      expect(evidence.freshness, EvidenceFreshness.current);
    });

    test('an old reading is ignored', () async {
      final sensor = InMemoryObservationSource()
        ..report(
          WeatherObservation(
            stationId: 'field-7',
            observedAt: testNow.subtract(const Duration(hours: 2)),
          ),
        );

      final result = await workerFor(
        FakeHttp(),
        sensors: [sensor],
      ).run(weatherRequest());

      expect(payload(result).observation, isNull);
      expect(result.evidence, hasLength(1));
    });

    test('a broken sensor does not fail the forecast', () async {
      final result = await workerFor(
        FakeHttp(),
        sensors: [_BrokenSensor()],
      ).run(weatherRequest());

      expect(result.status, TaskResultStatus.succeeded);
      expect(payload(result).observation, isNull);
    });

    test('the next sensor is tried when the first has nothing', () async {
      final second = InMemoryObservationSource()..report(reading);

      final result = await workerFor(
        FakeHttp(),
        sensors: [InMemoryObservationSource(), second],
      ).run(weatherRequest());

      expect(payload(result).observation, reading);
    });

    test('the operation is the same with or without sensors', () {
      expect(weatherForecastSpec.id, weatherForecastOperation);
      expect(weatherForecastSpec.inputs.map((port) => port.name), [
        weatherLocationPort,
        weatherDatePort,
      ]);
      expect(weatherForecastSpec.outputType, forecastValueType);
      expect(weatherForecastDescriptor().operationId, weatherForecastOperation);
      expect(weatherForecastDescriptor().privacyClasses, contains('location'));
    });
  });
}

class _NeverSource implements ForecastSource {
  @override
  Future<SourceForecast> fetch(
    ForecastQuery query, {
    required DateTime deadline,
  }) => Completer<SourceForecast>().future;
}

class _BrokenSensor implements ObservationSource {
  @override
  Future<WeatherObservation?> latest(
    GeoLocation location, {
    required Duration maxAge,
    required DateTime now,
  }) async => throw const SocketException('radio off');
}
