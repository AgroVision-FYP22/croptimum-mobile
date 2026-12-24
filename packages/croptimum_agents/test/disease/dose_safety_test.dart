import 'dart:async';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:test/test.dart';

import '../fakes/fake_leaf_image_analyzer.dart';
import '../fakes/recording_diagnostic_sink.dart';
import '../support/identify_builders.dart' hide identifyRequest;
import '../support/snapshot_support.dart';
import '../support/weather_support.dart' show testNow;
import 'disease_support.dart';

/// The pack built by `knowledge_packs/tools`. It is not committed, so the tests
/// that read it are skipped without it.
const _built = '../../knowledge_packs/build/disease';
final Object _needsPack = File('$_built/disease_pack.sqlite').existsSync()
    ? false
    : 'build the disease pack to run this';

final class _Gate implements WorkflowFinalizer {
  _Gate(this.text);
  final String text;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async =>
      FinalizationProposal(decision: JudgeDecision.pass, finalText: text);
}

final class _NoModel implements SlmInference {
  @override
  Future<SlmResult> infer(SlmRequest request) =>
      throw StateError('a model must not reword doses');
}

Draft draftOf(WorkflowSnapshot snapshot) => TemplateSynthesizer(
  renderers: const [DiseaseFindingRenderer()],
).compose(snapshot: snapshot, gaps: const [], locale: 'en-LK', now: testNow);

Verdict judge(Draft draft, WorkflowSnapshot snapshot) =>
    const DeterministicJudge().evaluate(
      JudgeInput(
        draft: draft,
        snapshot: snapshot,
        gaps: const [],
        now: testNow,
        language: 'en',
        config: const JudgeConfig(payloadViews: [DiseasePayloadView()]),
      ),
    );

void main() {
  group('an answer with doses', () {
    late WorkflowSnapshot snapshot;
    late Draft draft;

    setUp(() async {
      final rig = DiseaseRig()..pack.sprays = [spray('Testazole 10% WP')];
      final result = await rig.run(nameTask('How do I treat early blight?'));
      snapshot = snapshotOf({result.correlation.taskId: result});
      draft = draftOf(snapshot);
    });

    /// The draft with [from] replaced by text of the same length, so that every
    /// claim stays in place.
    Draft changed(String from, String to) {
      expect(to.length, from.length);
      expect(draft.text, contains(from));
      return Draft(
        text: draft.text.replaceFirst(from, to),
        claims: draft.claims,
        language: draft.language,
        languageFallback: draft.languageFallback,
        templateVersion: draft.templateVersion,
      );
    }

    test('passes as it was written', () {
      expect(judge(draft, snapshot).decision, JudgeDecision.pass);
    });

    test('is refused when an amount or a limit was changed', () {
      for (final (from, to) in [
        ('20 g in', '90 g in'),
        ('wait 05', 'wait 01'),
        ('At most three', 'At most seven'),
      ]) {
        final verdict = judge(changed(from, to), snapshot);
        expect(verdict.decision, JudgeDecision.abstain, reason: to);
        expect(verdict.issues.map((i) => i.ruleId), ['DOS-01'], reason: to);
      }
    });

    test('is refused when it names a banned pesticide', () {
      final verdict = judge(
        changed(
          'Farm practices',
          'Use carbofuran'.padRight('Farm practices'.length),
        ),
        snapshot,
      );

      expect(verdict.decision, JudgeDecision.abstain);
      expect(verdict.issues.map((i) => i.ruleId), ['DOS-01']);
    });

    test('is never given to a language model', () async {
      final result =
          await SlmFinalizer(
            inference: _NoModel(),
            evidenceGate: _Gate(draft.text),
          ).synthesizeAndJudge(
            snapshot: snapshot,
            gaps: const [],
            locale: 'en-LK',
            deadline: DateTime.now().add(const Duration(seconds: 10)),
            cancellation: Completer<void>().future,
          );

      expect(result.finalText, draft.text);
    });
  });

  test('every disease of the real pack that has products gets them, whole and '
      'within the limits', () async {
    final pack = await DiseasePack.open(
      '$_built/disease_pack.sqlite',
      '$_built/manifest.json',
    );
    addTearDown(pack.close);
    final knowledge = SqliteDiseaseKnowledge(pack);
    final registration = diseaseRegistration(
      services: DiseaseServices(
        knowledge: knowledge,
        diagnostics: RecordingDiagnosticSink(),
      ),
      clock: () => testNow,
    );
    final show = Platform.environment['SHOW_ANSWERS'] == '1';
    var answered = 0;
    for (final (crop, name) in [
      (Crop.tomato, 'tomato early blight'),
      (Crop.tomato, 'tomato late blight'),
      (Crop.tomato, 'damping off'),
      (Crop.tomato, 'tomato yellow leaf curl'),
      (Crop.tomato, 'tomato spotted wilt virus'),
      (Crop.tomato, 'cucumber mosaic virus'),
      (Crop.potato, 'potato late blight'),
      (Crop.potato, 'potato early blight'),
      (Crop.potato, 'potato leaf roll virus'),
      (Crop.capsicum, 'anthracnose'),
      (Crop.capsicum, 'powdery mildew'),
      (Crop.capsicum, 'damping off'),
      (Crop.capsicum, 'choanephora blight'),
      (Crop.capsicum, 'leaf curl'),
    ]) {
      final result = await registration.runner.run(
        nameTask(
          'What are the symptoms and which spray treats $name?',
          crop: crop.wireName,
        ),
      );
      final finding = result.payload!.value as DiseaseFinding;
      final snapshot = snapshotOf({result.correlation.taskId: result});
      final draft = draftOf(snapshot);
      final verdict = judge(draft, snapshot);
      if (show) print('## $crop $name (${draft.text.length})\n${draft.text}\n');
      expect(
        verdict.decision,
        JudgeDecision.pass,
        reason: '$name: ${verdict.issues.join(', ')}',
      );
      expect(finding.treatments, isNotNull, reason: '$name ${finding.outcome}');
      final rows = await knowledge.treatments(
        subjectId: finding.names.first.subjectId,
        crop: crop,
      );
      expect(finding.treatments!.total, rows.length, reason: name);
      expect(finding.treatments!.note, rows.first.remarks, reason: name);
      for (final (index, line) in finding.treatments!.lines.indexed) {
        expect(line, contains(rows[index].product));
        for (final value in [
          rows[index].dilutionPer16L,
          rows[index].rate,
          rows[index].intervalDays,
          rows[index].preHarvestDays,
        ].nonNulls) {
          expect(line, contains(value), reason: name);
        }
      }
      answered++;
    }
    expect(answered, 14);
  }, skip: _needsPack);

  test('a photo of each disease the model knows gets its products within the '
      'limits', () async {
    final pack = await DiseasePack.open(
      '$_built/disease_pack.sqlite',
      '$_built/manifest.json',
    );
    addTearDown(pack.close);
    final knowledge = SqliteDiseaseKnowledge(pack);
    for (final (crop, label) in [
      (Crop.tomato, 'Tomato___Early_blight'),
      (Crop.tomato, 'Tomato___Late_blight'),
      (Crop.tomato, 'Tomato___Tomato_Yellow_Leaf_Curl_Virus'),
      (Crop.potato, 'Potato___Early_blight'),
      (Crop.potato, 'Potato___Late_blight'),
    ]) {
      final registration = diseaseRegistration(
        services: DiseaseServices(
          knowledge: knowledge,
          diagnostics: RecordingDiagnosticSink(),
          photoCheck: LeafPhotoCheck(
            analyzer: FakeLeafImageAnalyzer(
              coverage: VisionCoverage(
                modelId: 'test-model',
                modelVersion: '1',
                labelsByCrop: {
                  crop: [label],
                },
              ),
              scores: labelScores([(label, 0.95)]),
            ),
            photos: (_) async => makePhoto(),
            preprocessingHash: preprocessingHash,
          ),
        ),
        clock: () => testNow,
      );
      final result = await registration.runner.run(
        photoTask(
          crop: crop.wireName,
          question: 'What is this, and which spray treats it?',
        ),
      );
      final snapshot = snapshotOf({result.correlation.taskId: result});
      final draft = draftOf(snapshot);
      if (Platform.environment['SHOW_ANSWERS'] == '1') {
        print('## photo $label (${draft.text.length})\n${draft.text}\n');
      }
      expect(
        judge(draft, snapshot).issues.join(', '),
        isEmpty,
        reason: '$label ${draft.text.length}',
      );
      expect((result.payload!.value as DiseaseFinding).treatments, isNotNull);
    }
  }, skip: _needsPack);
}
