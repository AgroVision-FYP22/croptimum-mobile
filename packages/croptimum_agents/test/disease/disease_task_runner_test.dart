import 'dart:async';
import 'dart:typed_data';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/builders.dart';
import '../support/identify_builders.dart' hide identifyRequest;
import '../support/snapshot_support.dart';
import '../support/weather_support.dart' show testNow;
import 'disease_support.dart';

/// The answer as the farmer gets it, after the Judge has checked it.
({String text, Verdict verdict}) answer(TaskOutcome result, {DateTime? now}) {
  final at = now ?? testNow;
  final taskId = result.correlation.taskId;
  final failed = result.payload == null;
  final snapshot = snapshotOf(
    {if (!failed) taskId: result},
    tasks: [
      TaskRecordSnapshot(
        taskId: taskId,
        state: failed
            ? TaskState.failed
            : result.status == TaskResultStatus.partial
            ? TaskState.partial
            : TaskState.succeeded,
        dependencies: const [],
        consumedInputs: const [],
        attemptCount: 1,
        activeAttempt: result.correlation,
      ),
    ],
  );
  final draft = TemplateSynthesizer(renderers: const [DiseaseFindingRenderer()])
      .compose(snapshot: snapshot, gaps: const [], locale: 'en-LK', now: at);
  final verdict = const DeterministicJudge().evaluate(
    JudgeInput(
      draft: draft,
      snapshot: snapshot,
      gaps: const [],
      now: at,
      language: 'en',
      config: const JudgeConfig(payloadViews: [DiseasePayloadView()]),
    ),
  );
  return (text: draft.text, verdict: verdict);
}

DiseaseFinding findingOf(TaskOutcome result) =>
    result.payload!.value as DiseaseFinding;

void main() {
  group('a photo', () {
    test('of one disease gets its name, guidance and source', () async {
      final result = await DiseaseRig().run(photoTask());
      final (:text, :verdict) = answer(result);

      expect(
        verdict.decision,
        JudgeDecision.pass,
        reason: verdict.issues.map((i) => i.code).join(', '),
      );
      expect(findingOf(result).outcome, DiseaseOutcome.identified);
      expect(text, contains('The photo most likely shows: Early blight.'));
      expect(text, contains('not a certainty'));
      expect(
        text,
        contains('Symptoms: Brown spots; with rings on old leaves.'),
      );
      expect(text, contains('Source: Tomato guide (2025-06-30).'));
      expect(text, contains('has not been measured'));
      expect(text, contains('An expert has not reviewed this guidance yet.'));
    });

    test('never shows its score', () async {
      final text = answer(await DiseaseRig().run(photoTask())).text;

      expect(text, isNot(contains('0.9')));
      expect(text, isNot(contains('%')));
    });

    test('that is undecided names several and says how they differ', () async {
      final rig = DiseaseRig()
        ..analyzer.scores = labelScores([
          (earlyBlightLabel, 0.5),
          (lateBlightLabel, 0.45),
        ]);
      final result = await rig.run(photoTask());
      final (:text, :verdict) = answer(result);

      expect(verdict.decision, JudgeDecision.pass);
      expect(findingOf(result).outcome, DiseaseOutcome.possibilities);
      expect(text, contains('It could be one of: Early blight, Late blight.'));
      expect(text, contains('How to tell them apart: Early blight has rings'));
      expect(text, contains('does not clearly match one disease'));
      expect(text, isNot(contains('most likely shows')));
    });

    test('of a healthy leaf says so and gives no treatment', () async {
      final rig = DiseaseRig()
        ..analyzer.scores = labelScores([(healthyLabel, 0.95)]);
      final (:text, :verdict) = answer(await rig.run(photoTask()));

      expect(verdict.decision, JudgeDecision.pass);
      expect(text, contains('looks most like a healthy tomato leaf'));
      expect(text, isNot(contains('Source:')));
    });

    test('of pest damage says it may be a pest', () async {
      final rig = DiseaseRig()
        ..analyzer.scores = labelScores([(mitesLabel, 0.95)]);
      final (:text, :verdict) = answer(await rig.run(photoTask()));

      expect(verdict.decision, JudgeDecision.pass);
      expect(text, contains('looks most like a pest: Spider mites.'));
      expect(text, contains('has no advice for pests'));
    });

    test('that matches nothing names nothing', () async {
      final rig = DiseaseRig()
        ..analyzer.scores = labelScores([(earlyBlightLabel, 0.2)]);
      final result = await rig.run(photoTask());
      final (:text, :verdict) = answer(result);

      expect(findingOf(result).outcome, DiseaseOutcome.noMatch);
      expect(verdict.decision, JudgeDecision.abstain);
      expect(text, contains('does not match well with anything'));
      expect(text, isNot(contains('Early blight')));
    });

    test('that is too poor asks for another one', () async {
      final rig = DiseaseRig()
        ..analyzer.assessment = ImageAssessment(
          quality: ImageQuality.rejected,
          reasons: [ImageIssue.tooSmall],
        );
      final result = await rig.run(photoTask());

      expect(findingOf(result).outcome, DiseaseOutcome.photoUnusable);
      expect(result.gaps, [DiseaseGaps.photoNeeded]);
      expect(answer(result).text, contains('Send a clear, close photo'));
      expect(rig.analyzer.calls, isNot(contains('classify')));
    });

    test('that is blurred says the result is less reliable', () async {
      final rig = DiseaseRig()
        ..analyzer.assessment = ImageAssessment(
          quality: ImageQuality.degraded,
          reasons: [ImageIssue.blurred],
        );
      final (:text, :verdict) = answer(await rig.run(photoTask()));

      expect(verdict.decision, JudgeDecision.pass);
      expect(text, contains('blurred, dark or too bright'));
    });

    test('that is not an image asks for another one', () async {
      final rig = DiseaseRig(
        photos: (path) async =>
            leafPhotoArtifact(path, Uint8List.fromList('GIF89a'.codeUnits)),
      );
      final result = await rig.run(photoTask());

      expect(result.gaps, [DiseaseGaps.photoNeeded]);
      expect(rig.analyzer.calls, isEmpty);
    });

    test('that cannot be read is a failure to retry', () async {
      final rig = DiseaseRig(
        photos: (_) => throw PortException(PortErrorCode.unavailable, 'gone'),
      );
      final result = await rig.run(photoTask());

      expect(result.failure!.code, TaskFailureCode.unavailable);
      expect(result.failure!.retryable, isTrue);
    });

    test('result is not used after it expired', () async {
      final result = await DiseaseRig().run(photoTask());
      final late = testNow.add(diseaseModelValidity + const Duration(hours: 1));
      final (:text, :verdict) = answer(result, now: late);

      expect(verdict.decision, JudgeDecision.abstain);
      expect(text, contains('has expired'));
      expect(text, isNot(contains('Early blight')));
    });

    test('with a question about a chemical gets the listed ones', () async {
      final rig = DiseaseRig()..pack.sprays = [spray('Testazole 10% WP')];
      final result = await rig.run(
        photoTask(question: 'Which fungicide should I spray?'),
      );
      final (:text, :verdict) = answer(result);

      expect(verdict.decision, JudgeDecision.pass);
      expect(
        text,
        contains(
          'Testazole 10% WP: 20 g in 16 litres of water; repeat after 7-10 '
          'days; wait 05 days before harvest.',
        ),
      );
      expect(text, contains('At most three times a season.'));
      expect(text, contains('ask your Agriculture Instructor'));
    });

    test('that is undecided gets no product, and is told why', () async {
      final rig = DiseaseRig()
        ..pack.sprays = [spray('Testazole 10% WP')]
        ..analyzer.scores = labelScores([
          (earlyBlightLabel, 0.5),
          (lateBlightLabel, 0.45),
        ]);
      final result = await rig.run(
        photoTask(question: 'Which fungicide should I spray?'),
      );
      final (:text, :verdict) = answer(result);

      expect(verdict.decision, JudgeDecision.pass);
      expect(findingOf(result).treatments, isNull);
      expect(text, isNot(contains('Testazole')));
      expect(text, contains('not certain which disease this is'));
    });

    test('carries dated model evidence and unknown-age guidance', () async {
      final result = await DiseaseRig().run(photoTask());
      final model = result.evidence.first;

      expect(model.kind, EvidenceKind.model);
      expect(model.sourceId, 'test-model');
      expect(model.locator, preprocessingHash);
      expect(model.freshness, Freshness.current);
      expect(model.uncertainty, 'uncalibrated_score');
      expect(
        result.evidence.skip(1).map((e) => (e.kind, e.freshness, e.sha256)),
        everyElement((EvidenceKind.document, Freshness.unknown, 'a' * 64)),
      );
      expect(findingOf(result).names.first.score, 0.9);
    });
  });

  group('a named disease', () {
    test('gets the guidance that was asked for', () async {
      final rig = DiseaseRig();
      final result = await rig.run(
        nameTask('How do I control early blight in tomato?'),
      );
      final (:text, :verdict) = answer(result);

      expect(
        verdict.decision,
        JudgeDecision.pass,
        reason: verdict.issues.map((i) => i.code).join(', '),
      );
      expect(text, startsWith('Guidance for Early blight:'));
      expect(
        text,
        contains('Farm practices: Remove and burn infected leaves.'),
      );
      expect(
        text,
        contains('Prevention: Rotate with a crop of another family.'),
      );
      expect(text, isNot(contains('Symptoms:')));
      expect(text, contains('Source: Tomato guide (2025-06-30).'));
      expect(rig.analyzer.calls, isEmpty);
    });

    test('works without the photo model', () async {
      final result = await DiseaseRig(hasModel: false)
          .run(nameTask('symptoms of early blight'));

      expect(findingOf(result).outcome, DiseaseOutcome.guidance);
    });

    test('from a reviewed pack is a complete result', () async {
      final rig = DiseaseRig()..pack.pack = makePack();
      final result = await rig.run(nameTask('symptoms of early blight'));

      expect(result.status, TaskResultStatus.succeeded);
      expect(answer(result).verdict.decision, JudgeDecision.pass);
    });

    test('without a listed product says so, and does not advise against '
        'treating', () async {
      final result = await DiseaseRig().run(
        nameTask('What dose of fungicide for early blight?'),
      );
      final (:text, :verdict) = answer(result);

      expect(verdict.decision, JudgeDecision.pass);
      expect(result.gaps, contains(DiseaseGaps.noTreatment));
      expect(text, contains('no Department of Agriculture product'));
      expect(text, contains('does not mean it cannot be treated'));
      expect(text, contains('Farm practices:'));
    });

    test('gets products only when a treatment is asked for', () async {
      final rig = DiseaseRig()..pack.sprays = [spray('Testazole 10% WP')];
      final result = await rig.run(nameTask('symptoms of early blight'));

      expect(findingOf(result).treatments, isNull);
      expect(rig.pack.calls, isNot(contains('treatments')));
    });

    test('shows three products and says how many there are', () async {
      final rig = DiseaseRig()
        ..pack.sprays = [for (var i = 1; i <= 5; i++) spray('Test$i WP')];
      final (:text, :verdict) = answer(
        await rig.run(nameTask('How do I treat early blight?')),
      );

      expect(verdict.decision, JudgeDecision.pass);
      expect(text, contains('(showing 3 of 5)'));
      expect(text, contains('Test3 WP'));
      expect(text, isNot(contains('Test4 WP')));
      expect(text.indexOf('Farm practices'), lessThan(text.indexOf('Test1')));
    });

    test('never shows a banned product a wrong pack holds', () async {
      final rig = DiseaseRig()
        ..pack.sprays = [
          spray('Brand X', actives: ['Carbofuran']),
          spray('Testazole 10% WP'),
        ];
      final (:text, :verdict) = answer(
        await rig.run(nameTask('How do I treat early blight?')),
      );

      expect(verdict.decision, JudgeDecision.pass);
      expect(text, isNot(contains('Brand X')));
      expect(text, contains('(showing 1 of 1)'));
    });

    test('says when a product is for the insect, not the virus', () async {
      final rig = DiseaseRig()
        ..pack.sprays = [spray('Testathrin', vectorOf: 'Early blight')];
      final (:text, :verdict) = answer(
        await rig.run(nameTask('How do I treat early blight?')),
      );

      expect(verdict.decision, JudgeDecision.pass);
      expect(text, contains('act on the insect that spreads'));
      expect(text, contains('not on the virus'));
    });

    test('keeps its products when it is stored and read back', () async {
      final rig = DiseaseRig()..pack.sprays = [spray('Testazole 10% WP')];
      final result = await rig.run(nameTask('How do I treat early blight?'));
      final finding = findingOf(result);
      final stored = const DiseaseFindingCodec().encode(finding);

      expect(
        (const DiseaseFindingCodec().decode(
          stored,
        ) as DiseaseFinding).verbatimLines,
        finding.verbatimLines,
      );
      expect(finding.verbatimLines, hasLength(2));
    });

    test('that could be several lists them', () async {
      final result = await DiseaseRig().run(nameTask('How do I cure blight?'));

      expect(findingOf(result).outcome, DiseaseOutcome.severalNames);
      expect(
        answer(result).text,
        contains('any of: Early blight, Late blight.'),
      );
    });

    test('that the guide lacks is not guessed', () async {
      final result = await DiseaseRig().run(nameTask('What is halo blight?'));

      expect(findingOf(result).outcome, DiseaseOutcome.nameNotFound);
      expect(answer(result).text, contains('does not name a disease'));
      expect(answer(result).verdict.decision, JudgeDecision.abstain);
    });

    test('without text for it says so', () async {
      final result = await DiseaseRig().run(nameTask('What is late blight?'));

      expect(result.gaps, [DiseaseGaps.noGuidance]);
      expect(answer(result).text, contains('nothing on this for Late blight'));
    });

    test('quotes the pack word for word', () async {
      final rig = DiseaseRig();
      final result = await rig.run(nameTask('Tell me about early blight'));
      final bodies = [
        for (final row in rig.pack.rows) row.body.replaceAll('\n', '; '),
      ];

      expect(findingOf(result).passages, hasLength(3));
      for (final passage in findingOf(result).passages) {
        expect(bodies, contains(passage.text));
      }
    });

    test('keeps the items of a list apart', () async {
      final rig = DiseaseRig()
        ..pack.rows = [
          passage('list', body: 'Use clean seeds\n Weed the field.\nRotate'),
        ];
      final result = await rig.run(nameTask('symptoms of early blight'));

      expect(
        findingOf(result).passages.single.text,
        'Use clean seeds; Weed the field. Rotate',
      );
    });

    test('with long text stays inside the answer limits', () async {
      final rig = DiseaseRig()
        ..pack.rows = [
          for (var i = 0; i < 3; i++)
            passage('long$i', body: 'A sentence about spots. ' * 60),
        ];
      final result = await rig.run(nameTask('symptoms of early blight'));
      final (:text, :verdict) = answer(result);

      expect(
        verdict.decision,
        JudgeDecision.pass,
        reason: verdict.issues.map((i) => i.code).join(', '),
      );
      expect(text.length, lessThanOrEqualTo(maxDraftLength));
      for (final passage in findingOf(result).passages) {
        expect(passage.text.length, lessThanOrEqualTo(diseaseMaxPassageLength));
        expect(passage.text, endsWith('.…'));
      }
    });
  });

  test('a crop outside the guide is refused before anything runs', () async {
    final rig = DiseaseRig();
    for (final task in [
      photoTask(crop: 'chilli'),
      nameTask('early blight', crop: 'chilli'),
    ]) {
      final result = await rig.run(task);
      expect(result.gaps, [DiseaseGaps.cropNotCovered]);
      expect(
        answer(result).text,
        contains('covers tomato, potato and capsicum, not chilli'),
      );
    }
    expect(rig.analyzer.calls, isEmpty);
    expect(rig.pack.calls, isEmpty);
  });

  test('a crop the model lacks says the photo check lacks it', () async {
    final result = await DiseaseRig().run(photoTask(crop: 'capsicum'));

    expect(result.gaps, [DiseaseGaps.unsupportedCrop]);
    expect(answer(result).text, contains('does not cover capsicum'));
  });

  group('fails honestly', () {
    test('without the photo model', () async {
      final rig = DiseaseRig(hasModel: false);
      final result = await rig.run(photoTask());
      final (:text, :verdict) = answer(result);

      expect(findingOf(result).outcome, DiseaseOutcome.photoNotChecked);
      expect(result.gaps, [DiseaseGaps.photoCheckMissing]);
      expect(verdict.decision, JudgeDecision.abstain);
      expect(text, contains('photo check is not available on this phone'));
      expect(rig.pack.calls, isEmpty);
    });

    for (final (error, code, retryable) in [
      (PortErrorCode.unavailable, TaskFailureCode.unavailable, true),
      (PortErrorCode.corrupt, TaskFailureCode.badResult, false),
      (PortErrorCode.timeout, TaskFailureCode.timeout, true),
      (PortErrorCode.invalidArgument, TaskFailureCode.interrupted, true),
    ]) {
      test('when the pack or the model reports ${error.name}', () async {
        final pack = DiseaseRig()
          ..pack.resolveError = PortException(error, 'pack');
        final model = DiseaseRig()
          ..analyzer.coverageError = PortException(error, 'model');

        for (final result in [
          await pack.run(nameTask('early blight')),
          await model.run(photoTask()),
        ]) {
          expect(result.failure!.code, code);
          expect(result.failure!.retryable, retryable);
        }
      });
    }

    test('and the farmer is told the information is not available', () async {
      final rig = DiseaseRig()
        ..pack.resolveError = PortException(PortErrorCode.corrupt, 'pack');
      final (:text, :verdict) = answer(await rig.run(nameTask('early blight')));

      expect(verdict.decision, JudgeDecision.abstain);
      expect(text, 'Plant disease information is not available right now.');
    });

    test('when something unexpected is thrown', () async {
      final rig = DiseaseRig()..pack.resolveError = StateError('secret path');
      final result = await rig.run(nameTask('early blight'));

      expect(result.failure!.code, TaskFailureCode.interrupted);
      expect(result.failure!.safeDetail, isNot(contains('secret')));
      expect(rig.diagnostics.entries.single.errorType, 'StateError');
    });

    test('when the deadline has passed', () async {
      final result = await DiseaseRig().run(photoTask(budget: Duration.zero));

      expect(result.failure!.code, TaskFailureCode.timeout);
    });

    test('at once when cancelled during a slow model call', () async {
      final cancel = Completer<void>();
      final never = Completer<ArtifactRef>();
      final rig = DiseaseRig(photos: (_) => never.future);
      final pending = rig.run(photoTask(cancellation: cancel.future));
      cancel.complete();
      final result = await pending;

      expect(result.status, TaskResultStatus.cancelled);
      expect(result.failure!.code, TaskFailureCode.cancelled);
      expect(rig.analyzer.calls, isEmpty);
    });

    test('for a missing input or another operation', () async {
      final rig = DiseaseRig();
      for (final task in [
        photoTask(photo: ''),
        photoTask(crop: ' '),
        nameTask(''),
        diseaseInvocation(diseaseLookupOperation, const {}),
      ]) {
        final result = await rig.run(task);
        expect(result.failure!.code, TaskFailureCode.invalidInput);
        expect(result.reads, hasLength(1));
      }
      final other = await rig.run(
        diseaseInvocation(const OperationId('disease.other'), const {}),
      );
      expect(other.failure!.code, TaskFailureCode.unsupported);
    });
  });

  test('a photo type is read from its bytes, not its name', () {
    ArtifactRef of(List<int> bytes) =>
        leafPhotoArtifact('leaf.txt', Uint8List.fromList(bytes));

    expect(of([0xFF, 0xD8, 0xFF, 0xE0]).mime, 'image/jpeg');
    expect(
      of([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).mime,
      'image/png',
    );
    expect(of('RIFF1234WEBP'.codeUnits).mime, 'image/webp');
    expect(() => of('RIFF1234WAVE'.codeUnits), throwsA(isA<PortException>()));
    expect(() => of([]), throwsA(isA<PortException>()));
  });
}
