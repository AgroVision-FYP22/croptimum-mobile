import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/weather_support.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);
  late AgentRegistration registration;

  setUp(() {
    registration = weatherRegistration(worker: workerFor(FakeHttp()));
  });

  test('offers the weather operation with its two inputs', () {
    final spec = registration.specs.single;

    expect(spec.id, weatherForecastOperation);
    expect(spec.inputs.map((port) => port.name), ['location', 'date']);
    expect(spec.outputType, forecastValueType);
  });

  test('has one local implementation that accepts location data', () {
    final descriptor = registration.descriptors.single;

    expect(descriptor.site, ExecutionSite.local);
    expect(descriptor.privacyClasses, containsAll(['public', 'location']));
  });

  test('starts with the agreed cost estimate', () {
    final estimate = registration.estimate(
      registration.descriptors.single.implementationId,
      now,
    );

    expect(estimate.estimatedLatency, const Duration(seconds: 1));
    expect(estimate.conservativeLatency, const Duration(seconds: 3));
    expect(estimate.estimatedTransferBytes, 5 * 1024);
    expect(estimate.estimatedPeakMemoryBytes, 8 * 1024 * 1024);
    expect(estimate.qualityLoss, 0);
    expect(estimate.observedAt, now);
  });

  test('supplies its codecs, wording and Judge view', () {
    expect(registration.codecs.map((c) => c.type), [
      locationValueType,
      forecastValueType,
    ]);
    expect(registration.renderers.single.type, forecastValueType);
    expect(registration.payloadViews.single, isA<WeatherPayloadView>());
  });

  test('has a roster in all three languages', () {
    for (final language in rosterLanguages) {
      expect(
        registration.roster[language]!.isComplete,
        isTrue,
        reason: language,
      );
    }
    expect(registration.roster['en']!.keywords, [
      'rain',
      'weather',
      'temperature',
      'forecast',
    ]);
  });

  group('the single default list', () {
    test('contains the weather agent', () {
      final all = defaultRegistrations(weather: workerFor(FakeHttp()));

      expect(all, hasLength(1));
      expect(all.single.specs.single.id, weatherForecastOperation);
    });

    test('gives the Planner a catalog with weather in it', () {
      final all = defaultRegistrations(weather: workerFor(FakeHttp()));

      final catalog = catalogFrom(
        all,
        turnId: 'turn-1',
        revision: 1,
        mode: ExecutionMode.mobile,
        policyVersion: 'policy-1',
      );

      expect(catalog.operation(weatherForecastOperation), isNotNull);
    });
  });

  group('the keyword fallback finds weather in each language', () {
    final all = [registration0()];

    for (final (question, language) in [
      ('Will it rain tomorrow?', 'en'),
      ('What is the TEMPERATURE this weekend', 'en'),
      ('හෙට වැසි ඇද වැටෙනවාද', 'si'),
      ('நாளை மழை பெய்யுமா', 'ta'),
      ('will it rain, හෙට', 'si'),
    ]) {
      test('"$question"', () {
        expect(keywordFallback(all, question, language), [
          weatherForecastOperation,
        ]);
      });
    }

    test('and nothing for an unrelated question', () {
      expect(
        keywordFallback(all, 'how do I prune a mango tree', 'en'),
        isEmpty,
      );
    });
  });
}

AgentRegistration registration0() =>
    weatherRegistration(worker: workerFor(FakeHttp()));
