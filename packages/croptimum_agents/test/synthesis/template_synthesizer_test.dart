import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../support/snapshot_support.dart';
import '../support/weather_support.dart';

void main() {
  final synthesizer = TemplateSynthesizer();

  Draft write(
    WorkflowSnapshot snapshot, {
    String locale = 'en-LK',
    DateTime? now,
    List<SettledGap> gaps = const [],
    TemplateSynthesizer? using,
  }) => (using ?? synthesizer).compose(
    snapshot: snapshot,
    gaps: gaps,
    locale: locale,
    now: now ?? testNow,
  );

  group('a complete forecast', () {
    late TaskResult result;
    late Draft draft;

    setUp(() async {
      result = await weatherResult();
      draft = write(snapshotOf({'t1': result}));
    });

    test('is written in fixed words', () {
      expect(
        draft.text,
        'Forecast rain for 2026-12-19: 3.2 mm.\n'
        'Expected temperature: 23 to 30.4 °C.\n'
        'Forecast issued 2026-12-18 14:30 (local time).\n'
        'This is a forecast for the wider area, not for this exact field.',
      );
      expect(draft.language, 'en');
      expect(draft.languageFallback, isFalse);
      expect(draft.reviewed, isTrue);
    });

    test('has one claim per line, each located in the text', () {
      expect(draft.claims.map((c) => c.kind), [
        ClaimKind.fact,
        ClaimKind.fact,
        ClaimKind.caveat,
        ClaimKind.caveat,
      ]);
      expect(
        draft.textOf(draft.claims[0]),
        'Forecast rain for 2026-12-19: 3.2 mm.',
      );
      var previousEnd = 0;
      for (final claim in draft.claims) {
        expect(claim.start, greaterThanOrEqualTo(previousEnd));
        expect(claim.end, greaterThan(claim.start));
        previousEnd = claim.end;
      }
    });

    test('binds every number to its exact value and evidence', () {
      final rain = draft.claims[0].values.single;
      final temperature = draft.claims[1].values;

      expect(rain.field, 'rainTenthsMm');
      expect(rain.value, 32);
      expect(rain.unit, tenthsMm);
      expect(rain.taskId, 't1');
      expect(rain.evidenceId, forecastEvidenceId);
      expect(temperature.map((v) => v.value), [230, 304]);
    });

    test('records what the text tells the reader about the age', () {
      final citation = draft.claims[0].citations.single;

      expect(citation.shownAs, EvidenceFreshness.current);
      expect(citation.shownIssuedAt, result.evidence.single.issuedAt);
      expect(draft.claims[2].citations.single, citation);
    });

    test('is identical when written twice', () {
      final again = write(snapshotOf({'t1': result}));

      expect(again.text, draft.text);
      expect(again.claims.length, draft.claims.length);
    });
  });

  group('languages', () {
    test('Sinhala and Tamil have the same claims as English', () async {
      final snapshot = snapshotOf({'t1': await weatherResult()});
      final english = write(snapshot);

      for (final (locale, language) in [('si-LK', 'si'), ('ta-LK', 'ta')]) {
        final draft = write(snapshot, locale: locale);

        expect(draft.language, language);
        expect(draft.text, isNot(english.text));
        expect(draft.reviewed, isFalse, reason: 'awaits native review');
        expect(
          draft.claims.map((c) => c.kind),
          english.claims.map((c) => c.kind),
        );
        expect(
          [for (final c in draft.claims) ...c.values.map((v) => v.value)],
          [for (final c in english.claims) ...c.values.map((v) => v.value)],
        );
        // Numbers and dates keep Latin digits.
        expect(draft.text, contains('2026-12-19'));
        expect(draft.text, contains('3.2'));
      }
    });

    test('an unsupported language falls back to English and says so', () async {
      final draft = write(
        snapshotOf({'t1': await weatherResult()}),
        locale: 'fr-FR',
      );

      expect(draft.language, 'en');
      expect(draft.languageFallback, isTrue);
    });

    test('every catalog has the same messages and placeholders', () {
      final english = messageCatalogs['en']!;
      for (final catalog in messageCatalogs.values) {
        expect(
          catalog.messages.keys.toSet(),
          english.messages.keys.toSet(),
          reason: catalog.language,
        );
        for (final key in english.messages.keys) {
          expect(
            catalog.placeholders(key),
            english.placeholders(key),
            reason: '${catalog.language}/$key',
          );
        }
      }
    });

    test('all wording is in Unicode NFC and not empty', () {
      for (final catalog in messageCatalogs.values) {
        for (final MapEntry(:key, :value) in catalog.messages.entries) {
          expect(value.trim(), isNotEmpty, reason: '${catalog.language}/$key');
          expect(unorm.nfc(value), value, reason: '${catalog.language}/$key');
        }
      }
    });

    test('a missing key or value is a programming error', () {
      final english = messageCatalogs['en']!;

      expect(() => english.render('nope', const {}), throwsStateError);
      expect(() => english.render('weather.rain', const {}), throwsStateError);
    });

    test('language detection ignores region and case', () {
      expect(languageOf('SI-lk').language, 'si');
      expect(languageOf('ta_LK').language, 'ta');
      expect(languageOf('en').fellBack, isFalse);
      expect(languageOf('').fellBack, isTrue);
    });
  });

  group('freshness is stated, not hidden', () {
    test('an older forecast is shown with its issue time', () async {
      final result = await weatherResult(
        http: FakeHttp(meta: ok(metaBody(age: const Duration(hours: 10)))),
      );

      final draft = write(snapshotOf({'t1': result}));

      expect(draft.text, contains('Forecast issued 2026-12-18 07:30'));
      expect(draft.claims[0].citations.single.shownAs, EvidenceFreshness.dated);
    });

    test('an unknown issue time says so and cites no time', () async {
      final result = await weatherResult(
        http: FakeHttp(metaError: socketError),
      );

      final draft = write(snapshotOf({'t1': result}));

      expect(draft.text, contains('Forecast time is unknown.'));
      expect(draft.text, isNot(contains('Forecast issued')));
      final citation = draft.claims[0].citations.single;
      expect(citation.shownAs, EvidenceFreshness.unknown);
      expect(citation.shownIssuedAt, isNull);
    });

    test('an expired forecast is not used', () async {
      final result = await weatherResult();

      final draft = write(
        snapshotOf({'t1': result}),
        now: testNow.add(const Duration(days: 2)),
      );

      expect(draft.text, 'The forecast has expired and is not used.');
      expect(draft.claims.single.kind, ClaimKind.limitation);
      expect(draft.claims.single.values, isEmpty);
    });
  });

  group('missing information becomes a visible limitation', () {
    test('rain not reported is a gap, never zero', () async {
      final result = await weatherResult(
        http: FakeHttp(forecast: ok(openMeteoBody(rain: null))),
      );

      final draft = write(snapshotOf({'t1': result}));

      expect(draft.text, isNot(contains('Forecast rain')));
      expect(draft.text, contains('The rain amount was not reported.'));
      expect(
        draft.claims.expand((c) => c.values).map((v) => v.field),
        isNot(contains('rainTenthsMm')),
      );
    });

    test('a failed task is worded by its operation', () {
      final draft = write(
        snapshotOf(
          const {},
          tasks: [
            record('t1', TaskState.failed),
            record('t2', TaskState.blocked, operation: 'soil.assess'),
          ],
        ),
      );

      expect(
        draft.text,
        'Weather information is not available right now.\n'
        'Some information could not be obtained.',
      );
      expect(draft.claims.map((c) => c.taskIds.single), ['t1', 't2']);
      expect(draft.claims.every((c) => c.kind == ClaimKind.limitation), isTrue);
    });

    test('a result nobody can word is reported, not invented', () {
      final draft = write(snapshotOf({'t2': adviceResult('t2')}));

      expect(draft.text, 'A result for t2 cannot be shown yet.');
    });

    test('a settled gap for an unknown task still appears', () {
      final draft = write(
        snapshotOf(const {}, tasks: []),
        gaps: const [SettledGap(taskId: 'ghost', reason: 'failed')],
      );

      expect(draft.claims.single.taskIds, ['ghost']);
    });

    test('an empty workflow still gives a limitation, not a blank answer', () {
      final draft = write(snapshotOf(const {}, tasks: []));

      expect(draft.text, 'Some information could not be obtained.');
    });
  });

  group('sensors', () {
    test('a fresh reading adds its own cited lines', () async {
      final sensor = InMemoryObservationSource()
        ..report(
          WeatherObservation(
            stationId: 'field-7',
            observedAt: testNow.subtract(const Duration(minutes: 5)),
            temperatureTenthsC: 281,
            humidityPercent: 74,
          ),
        );
      final result = await weatherResult(sensors: [sensor]);

      final draft = write(snapshotOf({'t1': result}));

      expect(draft.text, contains('Sensor field-7: temperature 28.1 °C.'));
      expect(draft.text, contains('Sensor field-7: humidity 74%.'));
      expect(draft.text, contains('Sensor reading taken 2026-12-18 17:25'));
      final reading = draft.claims
          .where(
            (c) =>
                c.citations.any((x) => x.evidenceId == observationEvidenceId),
          )
          .toList();
      expect(reading.map((c) => c.kind), [
        ClaimKind.fact,
        ClaimKind.fact,
        ClaimKind.caveat,
      ]);
      expect(reading.first.values.single.unit, tenthsC);
    });
  });

  group('length limits', () {
    test('optional lines are dropped first, caveats on facts stay', () async {
      final sensor = InMemoryObservationSource()
        ..report(
          WeatherObservation(
            stationId: 'field-7',
            observedAt: testNow.subtract(const Duration(minutes: 5)),
            temperatureTenthsC: 281,
          ),
        );
      final snapshot = snapshotOf({
        't1': await weatherResult(sensors: [sensor]),
      });

      final draft = write(snapshot, using: TemplateSynthesizer(maxClaims: 4));

      expect(draft.claims, hasLength(4));
      expect(draft.text, isNot(contains('Sensor')));
      expect(draft.text, contains('Forecast issued'));
    });
  });

  group('formatting', () {
    test('tenths read as decimals with Latin digits', () {
      expect(formatTenths(125), '12.5');
      expect(formatTenths(30), '3');
      expect(formatTenths(0), '0');
      expect(formatTenths(-5), '-0.5');
      expect(formatTenths(-35), '-3.5');
    });

    test('local time applies the location offset', () {
      expect(
        formatLocalTime(DateTime.utc(2026, 12, 18, 9), 19800),
        '2026-12-18 14:30',
      );
      expect(
        formatLocalTime(DateTime.utc(2026, 12, 18, 3), -5 * 3600),
        '2026-12-17 22:00',
      );
    });
  });
}
