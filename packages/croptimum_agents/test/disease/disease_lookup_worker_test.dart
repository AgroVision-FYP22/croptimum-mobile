import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_disease_knowledge.dart';
import '../fakes/recording_diagnostic_sink.dart';
import '../support/builders.dart';

void main() {
  late FakeDiseaseKnowledge knowledge;
  late RecordingDiagnosticSink sink;
  late DiseaseLookupWorker worker;

  setUp(() {
    knowledge = FakeDiseaseKnowledge();
    sink = RecordingDiagnosticSink();
    worker = DiseaseLookupWorker(knowledge: knowledge, diagnostics: sink);
  });

  Future<TaskResult> run([TaskRequest? request, TestContext? context]) async {
    final result = await worker.executeTask(
      request ?? lookupRequest(),
      (context ?? TestContext()).context,
    );
    expectContractValid(result);
    return result;
  }

  GuidancePayload guidance(TaskResult result) =>
      result.payload! as GuidancePayload;

  test('declares the capabilities the registry expects', () {
    final c = worker.capabilities;
    expect(c.agent, 'disease');
    expect(c.op, 'disease.lookup');
    expect(c.implId, 'disease.lookup.local.v1');
    expect(c.implementationVersion, 'disease.lookup.local.v1');
    expect(c.site, ExecutionSite.local);
    expect(c.lane, ExecutionLane.deterministic);
    expect(c.contractVersion, 1);
    expect(c.ports, {'topic': 'text', 'crop': 'text', 'aspect': 'text'});
    expect(c.requiredPorts, {'topic', 'crop'});
    expect(c.payloadType, 'Guidance');
    expect(c.requiredModels, isEmpty);
    expect(c.requiredPacks, ['croptimum.disease']);
    expect(c.supportsCancel, isTrue);
  });

  group('a successful lookup', () {
    setUp(() {
      knowledge.rows = [
        passage('p1', section: GuidanceSection.symptoms, body: 'Rings.'),
        passage('p2', section: GuidanceSection.prevention, body: 'Rotate.'),
        passage('p3', section: GuidanceSection.cause, body: 'A fungus.'),
      ];
    });

    test('turns passages into claims that cite matching evidence', () async {
      final result = await run();

      expect(result.status, TaskStatus.ok);
      expect(result.gaps, isEmpty);
      expect(result.error, isNull);
      final payload = guidance(result);
      expect(payload.subjectId, 'TOM_EARLY_BLIGHT');
      expect(payload.crop, Crop.tomato);
      expect(payload.passageIds, ['p1', 'p3', 'p2']);
      expect(
        [for (final c in payload.findings) c.text],
        ['Rings.', 'A fungus.', 'Rotate.'],
      );
      expect(
        [for (final c in payload.findings) c.evidenceIds.single],
        ['e1', 'e2', 'e3'],
      );
      expect([for (final e in result.evidence) e.locator], ['p1', 'p3', 'p2']);
    });

    test('lists the sections the passages came from, in order', () async {
      final payload = guidance(await run());
      expect(payload.sections, [
        GuidanceSection.symptoms,
        GuidanceSection.cause,
        GuidanceSection.prevention,
      ]);
    });

    test('cites reference guidance as dated, from the pack version', () async {
      final result = await run();
      for (final evidence in result.evidence) {
        expect(evidence.kind, EvidenceKind.document);
        expect(evidence.freshness, Freshness.dated);
        expect(evidence.sourceVersion, 'kb-2025-06');
        expect(evidence.retrievedAt, snapshotDate);
      }
    });

    test('stamps the result from the context clock and pack version', () async {
      final context = TestContext()..clock.advance(const Duration(seconds: 2));
      final result = await run(null, context);
      expect(result.producedAt, context.clock.nowUtc());
      expect(result.implementationVersion, 'disease.lookup.local.v1+0.1.0');
    });

    test('echoes the request correlation', () async {
      final request = lookupRequest();
      final result = await run(request);
      expect(result.correlation.toJson(), request.correlation.toJson());
    });

    test('asks for the topic as given, for the requested crop', () async {
      await run(lookupRequest(topic: 'Early  Blight'));
      expect(knowledge.resolvedTopic, 'Early  Blight');
      expect(knowledge.resolvedCrop, Crop.tomato);
    });

    test('asks for at most one passage for each section', () async {
      await run();
      expect(knowledge.requestedLimit, 6);
    });

    test('keeps only six passages when the pack has more', () async {
      knowledge.rows = [
        for (var i = 1; i <= 8; i++)
          passage('p$i', section: GuidanceSection.symptoms),
      ];
      final payload = guidance(await run());
      expect(payload.passageIds, ['p1', 'p2', 'p3', 'p4', 'p5', 'p6']);
    });

    test('cuts a long passage to the claim limit', () async {
      knowledge.rows = [passage('p1', body: '${'a' * 700}. ${'b' * 700}.')];
      final result = await run();
      expect(result.status, TaskStatus.ok);
      expect(
        guidance(result).findings.single.text.length,
        lessThanOrEqualTo(512),
      );
    });

    test('looks up a pest subject, which is not a healthy class', () async {
      knowledge.resolution = Resolved(
        subject(id: 'TOM_SPIDER_MITES', isPest: true),
      );
      knowledge.rows = [passage('p1', subjectId: 'TOM_SPIDER_MITES')];
      final result = await run();
      expect(result.status, TaskStatus.ok);
      expect(guidance(result).subjectId, 'TOM_SPIDER_MITES');
    });
  });

  group('aspect', () {
    const expected = {
      LookupAspect.symptoms: [GuidanceSection.symptoms],
      LookupAspect.cause: [GuidanceSection.cause, GuidanceSection.conditions],
      LookupAspect.control: [
        GuidanceSection.culturalControl,
        GuidanceSection.prevention,
        GuidanceSection.resistantVarieties,
      ],
      LookupAspect.prevention: [
        GuidanceSection.prevention,
        GuidanceSection.culturalControl,
      ],
      LookupAspect.all: [
        GuidanceSection.symptoms,
        GuidanceSection.cause,
        GuidanceSection.conditions,
        GuidanceSection.prevention,
        GuidanceSection.culturalControl,
        GuidanceSection.resistantVarieties,
      ],
    };

    for (final MapEntry(key: aspect, value: sections) in expected.entries) {
      test(
        '${aspect.wireName} searches ${sections.length} section(s)',
        () async {
          await run(lookupRequest(aspect: aspect.wireName));
          expect(knowledge.requestedSections, sections);
        },
      );
    }

    test('defaults to all', () async {
      await run(lookupRequest());
      expect(knowledge.requestedSections, expected[LookupAspect.all]);
    });

    test('never searches for chemical control', () async {
      for (final aspect in LookupAspect.values) {
        await run(lookupRequest(aspect: aspect.wireName));
        expect(
          knowledge.requestedSections!.map((s) => s.wireName),
          isNot(contains('chemical_control')),
        );
      }
    });

    test('returns passages in the order of the aspect sections', () async {
      knowledge.rows = [
        passage('p1', section: GuidanceSection.resistantVarieties),
        passage('p2', section: GuidanceSection.culturalControl),
        passage('p3', section: GuidanceSection.prevention),
      ];
      final payload = guidance(await run(lookupRequest(aspect: 'control')));
      expect(payload.passageIds, ['p2', 'p3', 'p1']);
      expect(payload.sections, [
        GuidanceSection.culturalControl,
        GuidanceSection.prevention,
        GuidanceSection.resistantVarieties,
      ]);
    });
  });

  group('a topic that cannot be answered', () {
    test('fails an unknown topic', () async {
      knowledge.resolution = const NotFound();
      final result = await run();
      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.invalidInput);
      expect(result.error?.field, 'topic');
      expect(result.gaps, [DiseaseGaps.unknownTopic]);
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });

    test('fails an ambiguous topic', () async {
      knowledge.resolution = Ambiguous([
        subject(id: 'TOM_EARLY_BLIGHT'),
        subject(id: 'TOM_LATE_BLIGHT', name: 'Late blight'),
      ]);
      final result = await run(lookupRequest(topic: 'blight'));
      expect(result.error?.code, TaskErrorCode.invalidInput);
      expect(result.error?.field, 'topic');
      expect(result.gaps, [DiseaseGaps.ambiguousTopic]);
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });

    test('fails a healthy class as an unknown topic', () async {
      knowledge.resolution = Resolved(
        subject(id: 'TOM_HEALTHY', name: 'Healthy tomato', isHealthy: true),
      );
      final result = await run(lookupRequest(topic: 'healthy'));
      expect(result.error?.code, TaskErrorCode.invalidInput);
      expect(result.error?.field, 'topic');
      expect(result.gaps, [DiseaseGaps.unknownTopic]);
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });

    test('still names the pack version in the version string', () async {
      knowledge.resolution = const NotFound();
      final result = await run();
      expect(result.implementationVersion, 'disease.lookup.local.v1+0.1.0');
    });
  });

  group('a pack that is not the disease pack', () {
    test('gives bad_result before any lookup', () async {
      knowledge.pack = PackInfo(
        packId: 'croptimum.soil',
        packVersion: '0.1.0',
        kbVersion: 'kb-2025-06',
        reviewStatus: ReviewStatus.reviewed,
      );
      final result = await run();
      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.badResult);
      expect(knowledge.calls, ['packInfo']);
      expect(result.implementationVersion, 'disease.lookup.local.v1');
      expect(sink.entries, isEmpty);
    });
  });

  group('a known disease without passages', () {
    test('is a partial result with an empty payload and a gap', () async {
      final result = await run();
      expect(result.status, TaskStatus.partial);
      expect(result.gaps, [DiseaseGaps.noGuidance]);
      expect(result.evidence, isEmpty);
      final payload = guidance(result);
      expect(payload.subjectId, 'TOM_EARLY_BLIGHT');
      expect(payload.sections, isEmpty);
      expect(payload.passageIds, isEmpty);
      expect(payload.findings, isEmpty);
    });

    test('does not report an unreviewed source it did not cite', () async {
      knowledge.pack = makePack(reviewStatus: ReviewStatus.unreviewed);
      final result = await run();
      expect(result.gaps, [DiseaseGaps.noGuidance]);
    });
  });

  group('an unreviewed pack', () {
    test('gives a partial result that names the gap', () async {
      knowledge.pack = makePack(reviewStatus: ReviewStatus.unreviewed);
      knowledge.rows = [passage('p1')];
      final result = await run();
      expect(result.status, TaskStatus.partial);
      expect(result.gaps, [DiseaseGaps.unreviewedSource]);
      expect(guidance(result).findings, hasLength(1));
      expect(result.evidence, hasLength(1));
    });

    test('a reviewed pack gives ok', () async {
      knowledge.rows = [passage('p1')];
      expect((await run()).status, TaskStatus.ok);
    });
  });

  group('data from the port that fails validation', () {
    Future<void> expectBadResult(
      List<Passage> returned, {
      TaskRequest? request,
    }) async {
      knowledge.passagesOverride = returned;
      final result = await run(request);
      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.badResult);
      expect(result.payload, isNull);
      expect(result.evidence, isEmpty);
      expect(sink.entries, isEmpty, reason: 'bad data is not a bug');
    }

    test('a passage about another subject', () async {
      await expectBadResult([passage('p1', subjectId: 'TOM_LATE_BLIGHT')]);
    });

    test('a passage for another crop', () async {
      await expectBadResult([passage('p1', crop: Crop.potato)]);
    });

    test('a passage from a section that was not requested', () async {
      await expectBadResult([
        passage('p1', section: GuidanceSection.cause),
      ], request: lookupRequest(aspect: 'symptoms'));
    });

    test('passages out of the requested order', () async {
      await expectBadResult([
        passage('p1', section: GuidanceSection.prevention),
        passage('p2', section: GuidanceSection.symptoms),
      ]);
    });

    test('a repeated passage', () async {
      await expectBadResult([passage('p1'), passage('p1')]);
    });

    test('more passages than the limit', () async {
      await expectBadResult([for (var i = 1; i <= 7; i++) passage('p$i')]);
    });

    test('a blank passage', () async {
      await expectBadResult([passage('p1', body: ' \n ')]);
    });

    test('a resolved subject for another crop', () async {
      knowledge.resolution = Resolved(
        subject(id: 'POT_EARLY_BLIGHT', crop: Crop.potato),
      );
      final result = await run();
      expect(result.error?.code, TaskErrorCode.badResult);
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });
  });
}
