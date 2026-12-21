import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/weather_support.dart' show testNow;
import 'soil_support.dart';

SoilFinding findingOf(TaskOutcome outcome) =>
    outcome.payload!.value as SoilFinding;

void main() {
  group('soil.fertilizer', () {
    test('copies the one schedule that fits, amounts unchanged', () async {
      final outcome = await soilRunner().run(fertilizerRequest());
      final plan = findingOf(outcome).plan!;

      expect(outcome.status, TaskResultStatus.succeeded);
      expect(plan.scheduleId, 'okra');
      expect(plan.stages.first.amounts.map((a) => a.amountTenths), [
        650,
        1100,
        650,
      ]);
      expect(plan.stages.first.amounts[1].soilTestAdvised, isTrue);
      expect(plan.stages[1].amounts[1].amountTenths, isNull);
      expect(plan.note, 'Apply with 10 t/ha of organic manure.');
      expect(outcome.evidence.single.id, soilScheduleEvidenceId);
      expect(outcome.evidence.single.kind, EvidenceKind.document);
      expect(
        outcome.outputDigest,
        canonicalDigest(findingOf(outcome).toCanonical()),
      );
    });

    test('works out field totals from the area', () async {
      final outcome = await soilRunner().run(
        fertilizerRequest(size: area(10, AreaUnit.acre)),
      );
      final plan = findingOf(outcome).plan!;

      expect(plan.areaTenThousandthsHa, 4047);
      expect(plan.stages.first.amounts.map((a) => a.fieldTotalTenths), [
        263,
        445,
        263,
      ]);
      expect(plan.stages[1].amounts[1].fieldTotalTenths, isNull);
    });

    test('does not scale a per-plant schedule by area', () async {
      final outcome = await soilRunner().run(
        fertilizerRequest(name: 'chilli', size: area(10, AreaUnit.acre)),
      );

      expect(outcome.status, TaskResultStatus.partial);
      expect(outcome.gaps, [gapSoilAreaPerPlant]);
      expect(findingOf(outcome).plan!.areaTenThousandthsHa, isNull);
    });

    test(
      'lists the tables and what tells them apart when several fit',
      () async {
        final outcome = await soilRunner().run(fertilizerRequest(name: 'rice'));
        final finding = findingOf(outcome);

        expect(outcome.status, TaskResultStatus.partial);
        expect(outcome.gaps, [gapSoilScheduleAmbiguous]);
        expect(finding.plan, isNull);
        expect(finding.choices, hasLength(4));
        expect(finding.needs, {ScheduleNeed.zone, ScheduleNeed.water});
      },
    );

    test('the field location picks the zone, the farmer the water', () async {
      final runner = soilRunner();

      final byMap = await runner.run(
        fertilizerRequest(name: 'paddy', at: colombo),
      );
      expect(findingOf(byMap).choices, [
        'Paddy, wet, irrigated',
        'Paddy, wet, rainfed',
      ]);
      expect(findingOf(byMap).needs, [ScheduleNeed.water]);

      final chosen = await runner.run(
        fertilizerRequest(
          name: 'paddy',
          at: colombo,
          given: FertilizerConditions(water: WaterRegime.rainfed),
        ),
      );
      final finding = findingOf(chosen);
      expect(chosen.status, TaskResultStatus.succeeded);
      expect(finding.plan!.scheduleId, 'paddy-wet-rainfed');
      expect(finding.site!.zoneCode, 'WL3');
      expect(chosen.evidence.map((e) => e.id), [
        soilScheduleEvidenceId,
        soilZoneEvidenceId,
      ]);
    });

    test('a crop with no table answers from the guides, as partial', () async {
      final knowledge = FakeSoilKnowledge();
      final outcome = await soilRunner(knowledge: knowledge)
          .run(fertilizerRequest(name: 'cassava'));
      final finding = findingOf(outcome);

      expect(outcome.gaps, [gapSoilNoSchedule]);
      expect(finding.passages.single.passageId, 12);
      expect(knowledge.queries.single, 'Cassava fertilizer');
      expect(outcome.evidence.single.id, 'P1');
    });

    test('an unknown crop with nothing in the guides is invalid', () async {
      final outcome = await soilRunner(
        knowledge: FakeSoilKnowledge(found: const []),
      ).run(fertilizerRequest(name: 'durian'));

      expect(outcome.status, TaskResultStatus.failed);
      expect(outcome.failure!.code, TaskFailureCode.invalidInput);
    });

    test('a name that means several crops is treated as unknown', () async {
      final outcome = await soilRunner(
        knowledge: FakeSoilKnowledge(
          crops: {
            'beans': [okra, paddy],
          },
          found: const [],
        ),
      ).run(fertilizerRequest(name: 'beans'));

      expect(outcome.failure!.code, TaskFailureCode.invalidInput);
    });
  });

  group('soil.profile', () {
    test('reads the topsoil and the zone of the place', () async {
      final outcome = await soilRunner().run(profileRequest());
      final site = findingOf(outcome).site!;

      expect(outcome.status, TaskResultStatus.succeeded);
      expect(site.zoneCode, 'WL3');
      expect(site.climaticZone, ClimaticZone.wet);
      expect(site.phHundredths, 490);
      expect(site.clayTenths, 313);
      expect(site.availableWaterThousandths, 115);
      final map = outcome.evidence.firstWhere((e) => e.id == soilMapEvidenceId);
      expect(map.kind, EvidenceKind.model);
      expect(map.uncertainty, 'modelled_1km_grid');
      expect(map.locator, 'cell/1234');
    });

    test('compares the map pH with the crop range', () async {
      final outcome = await soilRunner().run(profileRequest(name: 'okra'));
      final check = findingOf(outcome).phCheck!;

      expect(
        (check.minTenths, check.maxTenths, check.phHundredths),
        (60, 68, 490),
      );
      expect(outcome.evidence.map((e) => e.id), contains(soilCropPhEvidenceId));
    });

    test('says when the crop has no stated range', () async {
      final outcome = await soilRunner().run(profileRequest(name: 'paddy'));

      expect(outcome.gaps, [gapSoilNoCropRange]);
    });

    test('a cell without soil values still gives the zone', () async {
      final outcome = await soilRunner(
        map: FakeSoilMap(cell: colomboCell(zone: colomboZone, soil: false)),
      ).run(profileRequest());

      expect(outcome.gaps, [gapSoilNoSoilValues]);
      expect(outcome.evidence.map((e) => e.id), [soilZoneEvidenceId]);
    });

    test('a place off the map is invalid', () async {
      final outcome = await soilRunner().run(
        profileRequest(at: GeoLocation(latitude: 7.5, longitude: 79.0)),
      );

      expect(outcome.failure!.code, TaskFailureCode.invalidInput);
    });
  });

  group('soil.test', () {
    test('an acid test gives the lime rows on both sides', () async {
      final outcome = await soilRunner().run(
        testRequest(ph: 52, texture: LimeTexture.loam),
      );
      final finding = findingOf(outcome);

      expect(finding.phCheck!.phHundredths, 520);
      expect(finding.lime.map((r) => (r.phTenths, r.kgPerHectare)), [
        (50, 5000),
        (55, 3750),
      ]);
      expect(outcome.evidence.map((e) => e.id), [
        soilTestEvidenceId,
        soilCropPhEvidenceId,
        soilLimeEvidenceId,
      ]);
      expect(outcome.evidence.first.kind, EvidenceKind.user);
    });

    test('a test within range needs no lime', () async {
      final outcome = await soilRunner().run(testRequest(ph: 64));

      expect(findingOf(outcome).lime, isEmpty);
      expect(outcome.status, TaskResultStatus.succeeded);
    });

    test('without a crop range, the lime rows are still given', () async {
      final outcome = await soilRunner().run(
        testRequest(name: 'paddy', ph: 50),
      );

      expect(outcome.gaps, [gapSoilNoCropRange]);
      expect(findingOf(outcome).lime, hasLength(3));
    });
  });

  group('soil.guidance', () {
    test('quotes the best passages, each with its source', () async {
      final outcome = await soilRunner().run(guidanceRequest());
      final finding = findingOf(outcome);

      expect(finding.passages.map((p) => p.passageId), [11, 12]);
      // Both passages come from one page, so they share one evidence.
      expect(finding.passages.map((p) => p.evidenceId).toSet(), {'P1'});
      expect(outcome.evidence.map((e) => e.id), ['P1']);
    });

    test('nothing found is invalid, not an empty success', () async {
      final outcome = await soilRunner(
        knowledge: FakeSoilKnowledge(found: const []),
      ).run(guidanceRequest());

      expect(outcome.status, TaskResultStatus.failed);
      expect(outcome.failure!.code, TaskFailureCode.invalidInput);
    });

    test('long passages are cut at a word', () {
      final text = List.filled(100, 'word').join(' ');

      final cut = shortenPassage(text);

      expect(cut.length, lessThanOrEqualTo(soilMaxPassageLength + 1));
      expect(cut, endsWith('word…'));
    });
  });

  group('failures', () {
    test('an operation it does not own', () async {
      final outcome = await soilRunner().run(
        soilRequest(const OperationId('soil.unknown'), const {}),
      );

      expect(outcome.failure!.code, TaskFailureCode.unsupported);
    });

    test('a missing or mistyped input', () async {
      final runner = soilRunner();

      final missing = await runner.run(
        soilRequest(soilFertilizerOperation, const {}),
      );
      final mistyped = await runner.run(
        soilRequest(soilFertilizerOperation, {'crop': question('okra')}),
      );

      expect(missing.failure!.code, TaskFailureCode.invalidInput);
      expect(mistyped.failure!.code, TaskFailureCode.invalidInput);
    });

    test('a passed deadline', () async {
      final outcome = await soilRunner().run(
        soilRequest(soilFertilizerOperation, {
          'crop': crop('okra'),
        }, deadline: testNow),
      );

      expect(outcome.failure!.code, TaskFailureCode.timeout);
    });

    test('cancellation while the map is read', () async {
      final cancel = Completer<void>();
      final pending = soilRunner(map: FakeSoilMap(hang: true)).run(
        soilRequest(soilProfileOperation, {
          'location': place(colombo),
        }, cancellation: cancel.future),
      );
      cancel.complete();

      final outcome = await pending;
      expect(outcome.status, TaskResultStatus.cancelled);
    });

    test('a pack that cannot be read is retryable', () async {
      final outcome = await soilRunner(
        knowledge: FakeSoilKnowledge(
          fail: PortException(PortErrorCode.unavailable, 'closed'),
        ),
      ).run(fertilizerRequest());

      expect(outcome.failure!.code, TaskFailureCode.unavailable);
      expect(outcome.failure!.retryable, isTrue);
      expect(outcome.gaps, [gapSoilUnavailable]);
    });

    test('a damaged pack is a bad result, not retryable', () async {
      final outcome = await soilRunner(
        knowledge: FakeSoilKnowledge(
          fail: PortException(PortErrorCode.corrupt, 'bad digest'),
        ),
      ).run(fertilizerRequest());

      expect(outcome.failure!.code, TaskFailureCode.badResult);
      expect(outcome.failure!.retryable, isFalse);
    });
  });

  test('the payload survives storage unchanged', () async {
    const codec = SoilFindingCodec();
    for (final request in [
      fertilizerRequest(size: area(10, AreaUnit.acre)),
      fertilizerRequest(name: 'rice'),
      profileRequest(name: 'okra'),
      testRequest(texture: LimeTexture.clayLoam),
      guidanceRequest(),
    ]) {
      final finding = findingOf(await soilRunner().run(request));

      expect(codec.decode(codec.encode(finding)), finding);
    }
  });

  test('the input codecs round-trip', () {
    final values = <ValueCodec, Object>{
      const FieldAreaCodec(): FieldArea(amountTenths: 25, unit: AreaUnit.acre),
      const FertilizerConditionsCodec(): FertilizerConditions(
        zone: ClimaticZone.dry,
        water: WaterRegime.irrigated,
        district: 'Anuradhapura',
      ),
      const SoilTestCodec(): SoilTestValues(
        phTenths: 52,
        texture: LimeTexture.loam,
      ),
    };
    for (final MapEntry(key: codec, value: value) in values.entries) {
      expect(codec.decode(codec.encode(value)), value);
    }
  });
}
