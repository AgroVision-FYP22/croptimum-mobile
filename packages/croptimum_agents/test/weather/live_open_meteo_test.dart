@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

/// Calls the real weather service. Skipped unless `RUN_LIVE_WEATHER=1`, so the
/// normal test run never uses the network.
///
///     RUN_LIVE_WEATHER=1 dart test -t live
void main() {
  final enabled = Platform.environment['RUN_LIVE_WEATHER'] == '1';

  test(
    'the real service answers in the shape the parser expects',
    () async {
      final client = DartIoHttpClient();
      addTearDown(client.close);
      final worker = WeatherForecastWorker(
        forecastSource: OpenMeteoForecastSource(get: client.get),
      );
      final tomorrow = DateTime.now().toUtc().add(const Duration(days: 1));
      final date = tomorrow.toIso8601String().substring(0, 10);

      final result = await worker.run(
        TaskInvocation(
          correlation: TaskCorrelation(
            turnId: 'live',
            revision: 1,
            taskId: 't1',
            invocationId: 'live',
            requestId: 'live',
            attempt: 1,
            operationId: weatherForecastOperation,
            implementationId: weatherForecastImplementationId,
            site: ExecutionSite.local,
            inputDigest: 'live',
            contractVersion: 1,
            policyVersion: 'live',
          ),
          inputs: {
            weatherLocationPort: TypedValue(
              type: locationValueType,
              value: GeoLocation(latitude: 7.0, longitude: 80.0),
            ),
            weatherDatePort: TypedValue(type: dateValueType, value: date),
          },
          reads: const [],
          deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
          locale: 'en-LK',
          cancellation: Completer<void>().future,
        ),
      );

      expect(
        result.status,
        TaskResultStatus.succeeded,
        reason: '${result.failure?.safeDetail}',
      );
      final forecast = result.payload!.value as WeatherForecast;
      expect(forecast.date, date);
      expect(forecast.rainTenthsMm, isNotNull);
      expect(result.evidence.single.issuedAt, isNotNull);
    },
    skip: enabled ? false : 'Set RUN_LIVE_WEATHER=1 to call the real service.',
  );
}
