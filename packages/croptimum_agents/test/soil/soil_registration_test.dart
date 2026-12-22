import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/conformance.dart';
import '../support/snapshot_support.dart';
import '../support/weather_support.dart';
import 'soil_support.dart';

AgentRegistration weather() =>
    weatherRegistration(worker: workerFor(FakeHttp()));

/// One case per answer shape: the request, and a request of the same
/// operation that must fail.
final cases = <String, (TaskInvocation, TaskInvocation)>{
  'a full fertilizer schedule with field totals': (
    fertilizerRequest(size: area(10, AreaUnit.acre)),
    fertilizerRequest(name: ' '),
  ),
  'a choice of fertilizer tables': (
    fertilizerRequest(name: 'rice'),
    fertilizerRequest(name: ' '),
  ),
  'a schedule picked by the map zone': (
    fertilizerRequest(
      name: 'paddy',
      at: colombo,
      given: FertilizerConditions(water: WaterRegime.irrigated),
    ),
    fertilizerRequest(name: ' '),
  ),
  'no table, from the guides': (
    fertilizerRequest(name: 'cassava'),
    fertilizerRequest(name: ' '),
  ),
  'a soil profile with a crop check': (
    profileRequest(name: 'okra'),
    profileRequest(at: GeoLocation(latitude: 7.5, longitude: 79.0)),
  ),
  'a soil test with lime rows': (
    testRequest(ph: 52),
    testRequest(name: 'durian'),
  ),
  'a soil test at the end of the lime table': (
    testRequest(ph: 40, texture: LimeTexture.sandyLoam),
    testRequest(name: 'durian'),
  ),
  'general guidance': (guidanceRequest(), guidanceRequest(text: '  ')),
};

Future<void> main() async {
  // The kit compares the wording with the payload the request returns, so
  // each payload is produced first by the same runner.
  for (final MapEntry(key: name, value: (good, bad)) in cases.entries) {
    final payload = (await soilRunner().run(good)).payload!.value;
    group(name, () {
      runRegistrationConformance(
        soil(),
        alongside: [weather()],
        sampleRequest: good,
        badRequest: bad,
        samplePayload: payload,
      );
    });
  }

  group('registration', () {
    test('offers the four operations with their inputs', () {
      final specs = {for (final s in soil().specs) s.id.value: s};

      expect(specs.keys, [
        'soil.fertilizer',
        'soil.profile',
        'soil.test',
        'soil.guidance',
      ]);
      expect(
        specs['soil.fertilizer']!.inputs.map((p) => (p.name, p.required)),
        [
          ('crop', true),
          ('location', false),
          ('area', false),
          ('conditions', false),
        ],
      );
      expect(specs['soil.profile']!.inputs.map((p) => (p.name, p.required)), [
        ('location', true),
        ('crop', false),
      ]);
    });

    test('operations that read a location accept location privacy', () {
      for (final descriptor in soil().descriptors) {
        final readsLocation = soil().specs
            .firstWhere((s) => s.id == descriptor.operationId)
            .inputs
            .any((p) => p.privacyClass == 'location');
        expect(
          descriptor.privacyClasses.contains('location'),
          readsLocation,
          reason: descriptor.implementationId,
        );
      }
    });

    test('its keywords pick soil questions and nothing else', () {
      List<String> picked(String question) => [
        for (final id in keywordFallback([soil(), weather()], question, 'en'))
          id.value,
      ];

      expect(
        picked('How much fertiliser for okra?'),
        contains('soil.fertilizer'),
      );
      expect(picked('My soil is acidic'), contains('soil.test'));
      for (final other in [
        'Will the climate be dry tomorrow?',
        'Here is a photo of my phone',
        'Is it a good time to mop the floor?',
      ]) {
        expect(
          picked(other),
          isNot(contains('soil.fertilizer')),
          reason: other,
        );
      }
    });

    test('is offered only when both packs are present', () {
      List<String> operations(List<AgentRegistration> list) => [
        for (final r in list)
          for (final s in r.specs) s.id.value,
      ];
      final worker = workerFor(FakeHttp());

      expect(
        operations(defaultRegistrations(weather: worker)),
        isNot(contains('soil.fertilizer')),
      );
      expect(
        operations(
          defaultRegistrations(
            weather: worker,
            soilKnowledge: FakeSoilKnowledge(),
          ),
        ),
        isNot(contains('soil.fertilizer')),
      );
      expect(
        operations(
          defaultRegistrations(
            weather: worker,
            soilKnowledge: FakeSoilKnowledge(),
            soilMap: FakeSoilMap(),
          ),
        ),
        containsAll(['soil.fertilizer', 'soil.guidance']),
      );
    });
  });

  group('answers pass the Judge', () {
    final synthesizer = TemplateSynthesizer(
      renderers: const [WeatherFindingRenderer(), SoilFindingRenderer()],
    );
    const judge = DeterministicJudge();
    const config = JudgeConfig(
      payloadViews: [WeatherPayloadView(), SoilPayloadView()],
    );

    Future<(Draft, Verdict)> answer(TaskInvocation request) async {
      final outcome = await soilRunner().run(request);
      final snapshot = snapshotOf({'t1': outcome});
      final draft = synthesizer.compose(
        snapshot: snapshot,
        gaps: const [],
        locale: 'en-LK',
        now: testNow,
      );
      final verdict = judge.evaluate(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: testNow,
          language: draft.language,
          config: config,
        ),
      );
      return (draft, verdict);
    }

    for (final MapEntry(key: name, value: (good, _)) in cases.entries) {
      test(name, () async {
        final (draft, verdict) = await answer(good);

        expect(
          verdict.decision,
          JudgeDecision.pass,
          reason:
              '${verdict.issues.map((i) => i.code).join(', ')}\n'
              '${draft.text}',
        );
      });
    }

    test('a schedule is worded with its amounts and the source', () async {
      final (draft, _) = await answer(
        fertilizerRequest(size: area(10, AreaUnit.acre)),
      );

      expect(
        draft.text,
        contains(
          'Department of Agriculture fertilizer recommendation for Okra '
          '(Okra), in kg per hectare:',
        ),
      );
      expect(
        draft.text,
        contains(
          'Basal: Urea 65, TSP 110*, MOP 65 '
          '(your field: about 26.3, 44.5, 26.3 kg).',
        ),
      );
      expect(
        draft.text,
        contains('Amounts marked * should be confirmed with a soil test.'),
      );
      expect(
        draft.text,
        contains(
          'Source: Department of Agriculture: Okra (copied 2026-05-01). '
          'Check with your Agriculture Instructor before applying.',
        ),
      );
    });

    test('a choice of tables asks for what tells them apart', () async {
      final (draft, _) = await answer(fertilizerRequest(name: 'rice'));

      expect(
        draft.text,
        contains(
          'To pick the right table, tell me your zone (wet, intermediate or '
          'dry) or field location or whether it is irrigated or rainfed.',
        ),
      );
    });

    test('map values are called modelled, not a test', () async {
      final (draft, _) = await answer(profileRequest(name: 'okra'));

      expect(
        draft.text,
        contains('Topsoil pH (0–15 cm): 4.90, strongly acidic.'),
      );
      expect(draft.text, contains('is below that range'));
      expect(draft.text, contains('modelled values for a 1 km square'));
    });

    test('the longest schedule fits the size limits', () async {
      final long = FertilizerSchedule(
        scheduleId: 'long',
        label: 'Chilli (irrigated, dry zone, hybrid varieties)',
        unit: ScheduleUnit.kgPerHectare,
        source: doaSource,
        locator: 'long',
        conditions: ScheduleConditions(),
        note:
            'Apply 10 t/ha of well decomposed organic manure two weeks '
            'before planting and mix it well with the soil.',
        stages: [
          for (var i = 0; i < 6; i++)
            FertilizerStage(
              ordinal: i,
              label: 'Top dressing (${i * 2 + 2} weeks after planting)',
              amounts: [
                amount(Fertilizer.urea, 1100, test: true),
                amount(Fertilizer.tsp, 2750, test: true),
                amount(Fertilizer.mop, 1000, test: true),
              ],
            ),
        ],
      );
      final runner = SoilTaskRunner(
        knowledge: FakeSoilKnowledge(
          schedules: {
            'okra': [long],
          },
        ),
        map: FakeSoilMap(),
        clock: () => testNow,
      );
      final outcome = await runner.run(
        fertilizerRequest(size: area(10, AreaUnit.acre)),
      );
      final snapshot = snapshotOf({'t1': outcome});
      final draft = synthesizer.compose(
        snapshot: snapshot,
        gaps: const [],
        locale: 'en-LK',
        now: testNow,
      );
      final verdict = judge.evaluate(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: testNow,
          language: draft.language,
          config: config,
        ),
      );

      expect(
        draft.text.length,
        lessThanOrEqualTo(maxDraftLength),
        reason: draft.text,
      );
      expect(draft.claims.length, lessThanOrEqualTo(maxDraftClaims));
      expect(verdict.decision, JudgeDecision.pass, reason: draft.text);
    });
  });
}
