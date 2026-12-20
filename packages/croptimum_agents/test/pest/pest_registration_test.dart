import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:test/test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../support/conformance.dart';
import '../support/weather_support.dart';
import 'pest_support.dart';

AgentRegistration pest({PestAgent? agent}) => pestRegistration(
  agent:
      agent ??
      agentWith(
        confident(),
        FakeKnowledge(
          byClassResult: blackCutwormEvidence(),
          byNameResult: PestNamedEvidence(
            nameFound: true,
            evidence: blackCutwormEvidence(),
          ),
        ),
      ),
  clock: () => testNow,
);

AgentRegistration weather() =>
    weatherRegistration(worker: workerFor(FakeHttp()));

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);

  // The pest agent runs the shared kit, once for each operation.
  runRegistrationConformance(
    pest(),
    alongside: [weather()],
    sampleRequest: identifyRequest(),
    badRequest: identifyRequest(photo: ''),
    samplePayload: PestFinding(
      PestResult(
        status: PestStatus.identified,
        candidates: [cutworm, aphid],
        evidence: blackCutwormEvidence(),
      ),
    ),
  );
  runRegistrationConformance(
    pest(),
    sampleRequest: lookupRequest(),
    badRequest: lookupRequest(name: '  '),
    samplePayload: PestFinding(
      PestResult(status: PestStatus.guidance, evidence: blackCutwormEvidence()),
    ),
  );

  group('registration', () {
    test('offers both operations with their inputs', () {
      final specs = {for (final s in pest().specs) s.id.value: s};

      expect(specs.keys, ['pest.identify', 'pest.lookup']);
      expect(specs['pest.identify']!.inputs.map((p) => (p.name, p.required)), [
        ('photo', true),
        ('question', false),
      ]);
      expect(specs['pest.lookup']!.inputs.map((p) => (p.name, p.required)), [
        ('name', true),
        ('question', false),
      ]);
      expect(specs['pest.identify']!.outputType, pestFindingValueType);
    });

    test('a photo needs an implementation that accepts photos', () {
      final identify = pest().descriptors.firstWhere(
        (d) => d.operationId == pestIdentifyOperation,
      );

      expect(identify.privacyClasses, containsAll(['public', 'photo']));
      expect(
        pest().specs.first.inputs
            .firstWhere((p) => p.name == 'photo')
            .privacyClass,
        'photo',
      );
    });

    test('starts with the agreed estimates', () {
      final identify = pest().estimate(pestIdentifyImplementationId, now);
      final lookup = pest().estimate(pestLookupImplementationId, now);

      expect(identify.estimatedLatency, const Duration(milliseconds: 800));
      expect(identify.estimatedTransferBytes, 0);
      expect(identify.estimatedPeakMemoryBytes, 150 * 1024 * 1024);
      expect(lookup.estimatedLatency, const Duration(milliseconds: 50));
      expect(lookup.estimatedPeakMemoryBytes, 2 * 1024 * 1024);
      expect(identify.qualityLoss, 0);
      expect(lookup.qualityLoss, 0);
    });

    test('is in the default list only when an agent is given', () {
      final weatherWorker = workerFor(FakeHttp());

      expect(defaultRegistrations(weather: weatherWorker), hasLength(1));
      expect(
        defaultRegistrations(
          weather: weatherWorker,
          pest: agentWith(confident(), FakeKnowledge()),
        ).length,
        2,
      );
    });

    test('shares one catalog with weather and no duplicate operation', () {
      final catalog = catalogFrom(
        [weather(), pest()],
        turnId: 't',
        revision: 1,
        mode: ExecutionMode.mobile,
        policyVersion: 'p',
      );

      expect(catalog.operations.map((o) => o.id.value), [
        'weather.forecast',
        'pest.identify',
        'pest.lookup',
      ]);
    });
  });

  group('the keyword fallback', () {
    final all = [weather(), pest()];

    for (final (question, language, expected) in [
      ('What insect is on my leaf?', 'en', ['pest.identify', 'pest.lookup']),
      ('there is an aphid problem', 'en', ['pest.identify', 'pest.lookup']),
      ('පළිබෝධ ගැන කියන්න', 'si', ['pest.identify', 'pest.lookup']),
      ('இந்தப் பூச்சி என்ன', 'ta', ['pest.identify', 'pest.lookup']),
      (
        'rain and a worm',
        'en',
        ['weather.forecast', 'pest.identify', 'pest.lookup'],
      ),
    ]) {
      test('"$question"', () {
        expect(
          keywordFallback(all, question, language).map((o) => o.value),
          expected,
        );
      });
    }
  });

  group('wording', () {
    final context = RenderContext(now: now, policy: const FreshnessPolicy());
    const renderer = PestFindingRenderer();

    Future<List<Fragment>> fragmentsFor(
      PestAgent agent,
      TaskInvocation request,
    ) async {
      final result = await PestTaskRunner(
        agent: agent,
        clock: () => testNow,
      ).run(request);
      return renderer.render(result, context);
    }

    String textOf(List<Fragment> fragments, [String language = 'en']) =>
        fragments
            .map((f) => messageCatalogs[language]!.render(f.key, f.args))
            .join('\n');

    test(
      'a species is a fact that cites the classifier and the guide',
      () async {
        final fragments = await fragmentsFor(
          agentWith(
            confident(),
            FakeKnowledge(byClassResult: blackCutwormEvidence()),
          ),
          identifyRequest(),
        );

        expect(
          textOf(fragments),
          contains('The photo most likely shows: black cutworm.'),
        );
        expect(textOf(fragments), contains('Larvae can clip young seedlings'));
        expect(
          textOf(fragments),
          contains('Source: black_cutworm_profile, version pest-pack-1.'),
        );
        final identity = fragments.first;
        expect(identity.kind, ClaimKind.fact);
        expect(identity.values.single.field, 'classId');
        expect(identity.values.single.value, 18);
        expect(identity.citations.single.evidenceId, pestModelEvidenceId);
      },
    );

    test('the ranking is never presented as a probability', () async {
      final fragments = await fragmentsFor(
        agentWith(
          confident(),
          FakeKnowledge(byClassResult: blackCutwormEvidence()),
        ),
        identifyRequest(),
      );

      final text = textOf(fragments);
      expect(text, contains('not a certainty'));
      expect(text, isNot(contains('0.91')));
      expect(text, isNot(contains('%')));
    });

    test('a group-level label stays a group label', () async {
      final groupVision = PestVisionResult.scored(
        candidates: [
          const PestCandidate(
            id: 3,
            label: 'aphids',
            groupOnly: true,
            score: .9,
          ),
        ],
        closestClassId: 3,
        similarity: .8,
        agreement: 8,
      );

      final fragments = await fragmentsFor(
        agentWith(groupVision, FakeKnowledge()),
        identifyRequest(),
      );

      expect(textOf(fragments), contains('this group of pests: aphids'));
    });

    test(
      'an uncertain photo lists possibilities and names no single pest',
      () async {
        final fragments = await fragmentsFor(
          agentWith(unsure(), FakeKnowledge()),
          identifyRequest(),
        );

        final text = textOf(fragments);
        expect(
          text,
          contains('It could be one of: aphids, red mite, black cutworm.'),
        );
        expect(text, contains('does not clearly match one pest'));
        expect(text, isNot(contains('most likely shows')));
        expect(fragments.first.values.single.value, 3);
      },
    );

    test('a lookup shows the guidance and the source', () async {
      final fragments = await fragmentsFor(
        agentWith(
          confident(),
          FakeKnowledge(
            byNameResult: PestNamedEvidence(
              nameFound: true,
              evidence: blackCutwormEvidence(),
            ),
          ),
        ),
        lookupRequest(),
      );

      expect(textOf(fragments), startsWith('Guidance for black cutworm:'));
    });

    test('a long passage is shortened at a word', () async {
      final long = PestEvidence(
        classId: 18,
        label: 'black cutworm',
        document: 'doc',
        packVersion: 'v1',
        retrievedAt: DateTime.utc(2026, 12, 1),
        passages: [PestPassage(id: 1, section: 's', text: 'word ' * 200)],
      );

      final fragments = await fragmentsFor(
        agentWith(confident(), FakeKnowledge(byClassResult: long)),
        identifyRequest(),
      );

      final passage = fragments.firstWhere((f) => f.key == 'pest.passage');
      expect(
        passage.args['text']!.length,
        lessThanOrEqualTo(pestMaxPassageLength + 1),
      );
      expect(passage.args['text'], endsWith('…'));
    });

    test('every language has the same pest messages and placeholders', () {
      final english = messageCatalogs['en']!;
      final pestKeys = english.messages.keys.where(
        (k) => k.startsWith('pest.'),
      );

      expect(pestKeys, isNotEmpty);
      for (final language in ['si', 'ta']) {
        for (final key in pestKeys) {
          final catalog = messageCatalogs[language]!;
          expect(catalog.messages, contains(key), reason: '$language/$key');
          expect(
            catalog.placeholders(key),
            english.placeholders(key),
            reason: '$language/$key',
          );
          expect(
            unorm.nfc(catalog.messages[key]!),
            catalog.messages[key],
            reason: '$language/$key',
          );
        }
      }
    });
  });

  group('the Judge view and the codec', () {
    const view = PestPayloadView();
    final finding = PestFinding(
      PestResult(
        status: PestStatus.identified,
        candidates: [cutworm, aphid, mite],
        evidence: blackCutwormEvidence(),
      ),
    );

    test('the view reads the class and the listed count', () {
      expect(view.handles(finding), isTrue);
      expect(view.handles('text'), isFalse);
      expect(view.field(finding, 'classId'), 18);
      expect(view.field(finding, 'listedCandidateCount'), 3);
      expect(view.field(finding, 'unknown'), isNull);
      expect(view.unit('classId'), classIdUnit);
      expect(view.window(finding), isNull);
    });

    test('the view finds nothing for a photo that named no pest', () {
      final uncertain = PestFinding(
        PestResult(status: PestStatus.uncertain, candidates: [aphid]),
      );

      expect(view.field(uncertain, 'classId'), isNull);
      expect(view.field(uncertain, 'listedCandidateCount'), 1);
    });

    test('the codec keeps every digit of a score and the evidence', () {
      const codec = PestFindingCodec();

      final back = codec.decode(codec.encode(finding)) as PestFinding;

      expect(back, finding);
      expect(back.candidates.first.score, 0.9123456789);
      expect(back.evidence!.passages.single.section, 'damage');
      expect(back.evidence!.retrievedAt, DateTime.utc(2026, 12, 1));
    });

    test('the codec refuses a value of another class', () {
      expect(
        () => const PestFindingCodec().encode('text'),
        throwsArgumentError,
      );
    });

    test('the cloud-style field names are present', () {
      expect(finding.pestName, 'black cutworm');
      expect(finding.isUncertain, isFalse);
      expect(finding.candidates.map((c) => c.label), [
        'black cutworm',
        'aphids',
        'red mite',
      ]);
    });
  });
}
