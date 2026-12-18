import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/weather_support.dart';

void main() {
  final query = ForecastQuery(
    location: GeoLocation(latitude: 7.29, longitude: 80.63),
    date: '2026-12-19',
  );
  final deadline = testNow.add(const Duration(seconds: 30));

  OpenMeteoForecastSource sourceFor(FakeHttp http) =>
      OpenMeteoForecastSource(get: http.get, clock: () => testNow);

  Matcher failsWith(TaskFailureCode code) => throwsA(
    isA<ForecastSourceException>().having((e) => e.code, 'code', code),
  );

  test('reads one day into whole tenths with an issue time', () async {
    final http = FakeHttp();

    final forecast = await sourceFor(http).fetch(query, deadline: deadline);

    expect(forecast.date, '2026-12-19');
    expect(forecast.rainTenthsMm, 32);
    expect(forecast.maxTenthsC, 304);
    expect(forecast.minTenthsC, 230);
    expect(forecast.utcOffsetSeconds, 19800);
    expect(forecast.issuedAt, testNow.subtract(const Duration(hours: 3)));
    expect(forecast.retrievedAt, testNow);
    expect(forecast.sourceVersion, openMeteoModel);
    expect(forecast.rawDigest, hasLength(64));
    expect(forecast.gridLocation, GeoLocation(latitude: 7.0, longitude: 80.0));
  });

  test(
    'asks for the position, the day, the zone and the pinned model',
    () async {
      final http = FakeHttp();

      await sourceFor(http).fetch(query, deadline: deadline);

      final params = http.forecastCalls.single.queryParameters;
      expect(params['latitude'], '7.29');
      expect(params['longitude'], '80.63');
      expect(params['timezone'], 'auto');
      expect(params['models'], openMeteoModel);
      expect(params['start_date'], '2026-12-19');
      expect(params['end_date'], '2026-12-19');
      expect(params['daily'], contains('precipitation_sum'));
    },
  );

  test('leaves the issue time unknown when the metadata call fails', () async {
    for (final http in [
      FakeHttp(metaError: socketError),
      FakeHttp(metaError: timeoutError),
      FakeHttp(meta: status(500)),
      FakeHttp(meta: ok([123])),
    ]) {
      final forecast = await sourceFor(http).fetch(query, deadline: deadline);

      expect(forecast.issuedAt, isNull);
      expect(forecast.rainTenthsMm, 32);
    }
  });

  test('does not trust an issue time in the future', () async {
    final http = FakeHttp(meta: ok(metaBody(age: const Duration(hours: -2))));

    expect(
      (await sourceFor(http).fetch(query, deadline: deadline)).issuedAt,
      isNull,
    );
  });

  test('keeps a missing value missing, not zero', () async {
    final http = FakeHttp(forecast: ok(openMeteoBody(rain: null, low: null)));

    final forecast = await sourceFor(http).fetch(query, deadline: deadline);

    expect(forecast.rainTenthsMm, isNull);
    expect(forecast.minTenthsC, isNull);
    expect(forecast.maxTenthsC, 304);
  });

  test('rounds away float noise and keeps zero rain as zero', () async {
    final http = FakeHttp(
      forecast: ok(openMeteoBody(rain: 0, high: 30.449999999999996)),
    );

    final forecast = await sourceFor(http).fetch(query, deadline: deadline);

    expect(forecast.rainTenthsMm, 0);
    expect(forecast.maxTenthsC, 304);
  });

  test('caches the run time for a few minutes', () async {
    final http = FakeHttp();
    final source = sourceFor(http);

    await source.fetch(query, deadline: deadline);
    await source.fetch(query, deadline: deadline);

    expect(
      http.calls.where((uri) => uri.path.contains('/data/')),
      hasLength(1),
    );
    expect(http.forecastCalls, hasLength(2));
  });

  group('failures', () {
    test('rate limiting carries the delay the provider asked for', () {
      final http = FakeHttp(
        forecast: status(429, headers: {'retry-after': '30'}),
      );

      expect(
        sourceFor(http).fetch(query, deadline: deadline),
        throwsA(
          isA<ForecastSourceException>()
              .having((e) => e.code, 'code', TaskFailureCode.rateLimited)
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(seconds: 30),
              ),
        ),
      );
    });

    test('maps each HTTP status', () {
      final expected = {
        400: TaskFailureCode.invalidInput,
        404: TaskFailureCode.unavailable,
        500: TaskFailureCode.unavailable,
        503: TaskFailureCode.unavailable,
        418: TaskFailureCode.badResult,
      };
      for (final MapEntry(key: code, value: failure) in expected.entries) {
        expect(
          sourceFor(FakeHttp(forecast: status(code)))
              .fetch(query, deadline: deadline),
          failsWith(failure),
          reason: 'HTTP $code',
        );
      }
    });

    test('maps network errors and timeouts', () {
      expect(
        sourceFor(FakeHttp(forecastError: socketError))
            .fetch(query, deadline: deadline),
        failsWith(TaskFailureCode.network),
      );
      expect(
        sourceFor(FakeHttp(forecastError: timeoutError))
            .fetch(query, deadline: deadline),
        failsWith(TaskFailureCode.timeout),
      );
    });

    test('does not call the provider after the deadline', () async {
      final http = FakeHttp();

      await expectLater(
        sourceFor(http).fetch(query, deadline: testNow),
        failsWith(TaskFailureCode.timeout),
      );
      expect(http.calls, isEmpty);
    });

    test('rejects a response that is not a usable forecast', () {
      final bad = <String, List<int>>{
        'not json': [0x7b, 0x7b],
        'missing day': openMeteoBody(includeDate: false),
        'other day': openMeteoBody(date: '2026-12-20'),
        'rain in inches': openMeteoBody(rainUnit: 'inch'),
        'temperature in fahrenheit': openMeteoBody(tempUnit: '°F'),
        'negative rain': openMeteoBody(rain: -1),
        'text rain': openMeteoBody(rain: 'lots'),
        'inverted range': openMeteoBody(high: 20.0, low: 25.0),
      };
      for (final MapEntry(key: name, value: body) in bad.entries) {
        expect(
          sourceFor(FakeHttp(forecast: ok(body)))
              .fetch(query, deadline: deadline),
          failsWith(TaskFailureCode.badResult),
          reason: name,
        );
      }
    });
  });
}
