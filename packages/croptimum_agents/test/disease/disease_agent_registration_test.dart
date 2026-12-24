import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../support/conformance.dart';
import '../support/weather_support.dart';
import 'disease_support.dart';

void main() {
  final rig = DiseaseRig();
  final weather = weatherRegistration(worker: workerFor(FakeHttp()));
  final photoFinding = DiseaseFinding(
    outcome: DiseaseOutcome.identified,
    crop: 'tomato',
    names: const [
      DiseaseName(
        subjectId: 'TOM_EARLY_BLIGHT',
        name: 'Early blight',
        score: 0.9123456789,
      ),
    ],
    passages: const [
      DiseaseText(
        evidenceId: 'e1',
        text: 'Brown spots.',
        sourceTitle: 'Guide',
        sourceDate: '2025-06-30',
        section: GuidanceSection.symptoms,
      ),
    ],
    difference: const DiseaseText(
      evidenceId: 'e2',
      text: 'Rings.',
      sourceTitle: 'Guide',
      sourceDate: '2025-06-30',
    ),
  );

  runRegistrationConformance(
    rig.registration,
    alongside: [weather],
    sampleRequest: photoTask(),
    badRequest: photoTask(photo: ''),
    samplePayload: photoFinding,
  );
  runRegistrationConformance(
    rig.registration,
    sampleRequest: nameTask('How do I control early blight?'),
    badRequest: nameTask(' '),
    samplePayload: DiseaseFinding(
      outcome: DiseaseOutcome.guidance,
      crop: 'tomato',
      names: const [
        DiseaseName(subjectId: 'TOM_EARLY_BLIGHT', name: 'Early blight'),
      ],
    ),
  );

  List<AgentRegistration> registrations({bool disease = false}) =>
      defaultRegistrations(
        weather: workerFor(FakeHttp()),
        disease: disease ? rig.services : null,
      );

  group('the Planner prompt', () {
    // Digests taken from the code as it was before this agent existed.
    const wholePlan =
        '20905d944370a325e8eb62fb0242add486252b866f56092dab7f759ebe07f1ad';
    const trained =
        '88b18bae5dc17b2fc9c2da352f246e97b2f8380240099e933ea090e91c33ad9e';
    const topics =
        '982872115652ec20aec3e480b32a520b35473179052995f3434a5f2c52d71368';

    String wholePlanOf(List<OperationSpec> declared) =>
        WholePlanPrompt(declared).instructions;
    String trainedOf(List<OperationSpec> declared) =>
        TrainedPlannerPrompt(trainedPlannerChoices(declared)).instructions;
    String digest(String text) => bytesDigest(text.codeUnits);

    test('is byte for byte the same without the agent', () {
      final absent = declaredOperationsFor(registrations());

      for (final declared in [declaredOperations, absent]) {
        expect(digest(wholePlanOf(declared)), wholePlan);
        expect(digest(trainedOf(declared)), trained);
      }
      expect(plannerTopicsFor(absent), same(plannerTopics));
      expect(
        canonicalDigest([
          for (final topic in plannerTopics)
            {
              'n': topic.name,
              'd': topic.description,
              'e': topic.examples,
              'k': topic.keywords,
              'o': [
                for (final o in topic.operations)
                  {'id': o.id.value, 'c': o.cues},
              ],
            },
        ]),
        topics,
      );
    });

    test('with the agent changes only in the whole-plan list', () {
      final declared = declaredOperationsFor(registrations(disease: true));

      expect(digest(trainedOf(declared)), trained);
      final before = wholePlanOf(declaredOperations).split('\n');
      final after = wholePlanOf(declared).split('\n');
      expect(after.where((line) => !before.contains(line)), [
        contains('disease.identify'),
        contains('disease.lookup'),
      ]);
      expect(after.where(before.contains), before);

      final (now, then) = (plannerTopicsFor(declared), plannerTopics);
      expect(
        [for (final t in now) (t.name, t.description, t.examples.join())],
        [for (final t in then) (t.name, t.description, t.examples.join())],
      );
    });
  });

  test('is optional and comes last', () {
    expect(registrations().expand((r) => r.specs), weatherSpecs);
    expect(
      registrations(disease: true).last.specs.map((spec) => spec.id.value),
      ['disease.identify', 'disease.lookup'],
    );
  });

  test('topics lead a photo and a name to different operations', () {
    final topic = plannerTopicsFor(diseaseSpecs)
        .singleWhere((topic) => topic.name == 'disease');
    OperationId first(String question) =>
        topic.operations.firstWhere((o) => o.matches(question)).id;

    expect(first('What disease is in this photo?'), diseaseIdentifyOperation);
    expect(first('How do I treat early blight?'), diseaseLookupOperation);
  });

  test('keywords choose the lookup and never ask for a photo', () {
    final all = registrations(disease: true);

    expect(keywordFallback(all, 'How do I treat late blight?', 'en'), [
      diseaseLookupOperation,
    ]);
    expect(keywordFallback(all, 'Can I trust my carrots?', 'en'), isEmpty);
  });

  test('keywords cannot select an operation the agent lacks', () {
    expect(
      () => AgentRegistration(
        specs: weather.specs,
        descriptors: weather.descriptors,
        estimate: weather.estimate,
        runner: weather.runner,
        roster: weather.roster,
        keywordOperations: const {diseaseLookupOperation},
      ),
      throwsArgumentError,
    );
  });

  test('only an implementation that may read photos gets the photo', () {
    expect(diseaseIdentifySpec.inputs.first.privacyClass, 'photo');
    expect(diseaseIdentifyDescriptor().privacyClasses, contains('photo'));
    expect(diseaseLookupDescriptor().privacyClasses, isNot(contains('photo')));
  });

  group('the stored result', () {
    const codec = DiseaseFindingCodec();

    test('keeps every field', () {
      final back = codec.decode(codec.encode(photoFinding)) as DiseaseFinding;

      expect(back, photoFinding);
      expect(back.names.single.score, 0.9123456789);
      expect(back.passages.single.section, GuidanceSection.symptoms);
      expect(back.difference!.section, isNull);
    });

    test('refuses other values', () {
      expect(() => codec.encode('text'), throwsArgumentError);
    });
  });

  test('the Judge sees an accepted answer only when there is one', () {
    const view = DiseasePayloadView();
    DiseaseFinding undecided(DiseaseOutcome outcome) => DiseaseFinding(
      outcome: outcome,
      crop: 'tomato',
      names: const [
        DiseaseName(subjectId: 'a', name: 'A', score: 0.5),
        DiseaseName(subjectId: 'b', name: 'B', score: 0.4),
        DiseaseName(subjectId: 'c', name: 'A', score: 0.1),
      ],
    );

    expect(view.field(photoFinding, 'accepted'), 1);
    expect(view.field(photoFinding, 'listedCandidateCount'), isNull);
    final open = undecided(DiseaseOutcome.possibilities);
    expect(view.field(open, 'accepted'), isNull);
    expect(view.field(open, 'listedCandidateCount'), 2);
    expect(view.field(undecided(DiseaseOutcome.noMatch), 'accepted'), isNull);
    expect(view.handles('text'), isFalse);
  });

  test('every language has every disease message', () {
    final english = messageCatalogs['en']!;
    final keys = english.messages.keys.where((k) => k.startsWith('disease.'));
    expect(keys, hasLength(greaterThan(25)));
    for (final language in ['si', 'ta']) {
      for (final key in keys) {
        expect(
          messageCatalogs[language]!.placeholders(key),
          english.placeholders(key),
          reason: '$language/$key',
        );
      }
    }
  });
}
