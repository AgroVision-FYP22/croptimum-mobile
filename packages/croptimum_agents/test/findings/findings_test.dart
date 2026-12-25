import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../finalization/slm_finalizer_test.dart' show FakeInference;
import '../support/snapshot_support.dart';

final _now = DateTime.utc(2026, 12, 25, 7);
const _metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);

/// A real cloud result, as the bridge will hand it to the workflow.
TaskOutcome cloud(
  String name, {
  String taskId = 't1',
  List<Finding>? findings,
  List<String>? gaps,
}) {
  final json = jsonDecode(
    File('../croptimum_contracts/test/fixtures/edge_handle/$name.json')
        .readAsStringSync(),
  ) as Map<String, Object?>;
  final missing = gaps ?? (json['gaps']! as List).cast<String>();
  return TaskOutcome(
    correlation: TaskCorrelation(
      turnId: 'turn-1',
      revision: 1,
      taskId: taskId,
      invocationId: 'i-$taskId',
      requestId: 'r-$taskId',
      attempt: 1,
      operationId: OperationId((json['correlation']! as Map)['op'] as String),
      implementationId: 'cloud',
      site: ExecutionSite.cloud,
      inputDigest: 'digest',
      contractVersion: 1,
      policyVersion: 'policy-1',
    ),
    status: missing.isEmpty
        ? TaskResultStatus.succeeded
        : TaskResultStatus.partial,
    findings:
        findings ??
        [for (final f in json['findings']! as List) Finding.fromJson(f)],
    evidence: [
      for (final e in json['evidence']! as List) EvidenceReference.fromJson(e),
    ],
    gaps: missing,
    outputDigest: 'out',
    producedAt: _now,
    implementationVersion: 'edge-1',
  );
}

Finding finding(
  String id, {
  String kind = 'control',
  String text = 'Do this.',
  String safety = 'none',
  String importance = 'essential',
  String? condition,
  String subject = 'aphids',
  List<String> from = const ['DOA20'],
}) => Finding(
  id: id,
  kind: kind,
  text: text,
  safety: safety,
  importance: importance,
  condition: condition,
  subject: subject,
  evidenceIds: from,
);

Future<FinalizationProposal> check(
  WorkflowSnapshot snapshot, {
  WorkflowFinalizer Function(WorkflowFinalizer gate)? wrap,
}) {
  final gate = DeterministicFinalizer(clock: () => _now);
  return (wrap?.call(gate) ?? gate).synthesizeAndJudge(
    snapshot: snapshot,
    gaps: const [],
    locale: 'en-LK',
    deadline: DateTime.utc(2100),
    cancellation: Completer<void>().future,
  );
}

const _pest = 'task-result.findings-only';
const _weather = 'task-result.weather.ok';

void main() {
  test('a cloud pest result becomes labelled lines that pass', () async {
    final result = await check(snapshotOf({'t1': cloud(_pest)}));

    expect(result.decision, JudgeDecision.pass, reason: result.safeReason);
    final lines = result.finalText!.split('\n');
    expect(lines.first, 'Guidance for Brown planthopper:');
    expect(
      lines.where((l) => l.startsWith('Farm practices: ')).single,
      allOf(
        contains('Cultivate resistant varieties.'),
        contains('Select a safer insecticide if required.'),
      ),
    );
    expect(lines, contains(startsWith('Damage: Heavy infestations')));
    expect(lines, contains(startsWith('- Buprofezin 10% WP. Mix in 16')));
    expect(lines, contains(startsWith('Note from the book: Apply')));
    expect(result.finalText, isNot(contains('The farmer asked')));
  });

  test('the other real results pass too', () async {
    for (final name in [
      _weather,
      'task-result.soil.ok',
      'task-result.soil.partial',
    ]) {
      final result = await check(snapshotOf({'t1': cloud(name)}));
      expect(result.decision, JudgeDecision.pass, reason: name);
    }
  });

  test('the model reads cloud and local-style facts, never a dose', () async {
    final model = FakeInference([
      const SlmSuccess('Better not: 12.3 mm of rain is forecast.', _metrics),
      const SlmSuccess('PASS', _metrics),
    ]);
    final result = await check(
      snapshotOf({'t1': cloud(_pest), 't2': cloud(_weather, taskId: 't2')}),
      wrap: (gate) => AnsweringFinalizer(
        question: 'Can I spray for planthoppers tomorrow?',
        inference: model,
        evidenceGate: gate,
      ),
    );

    expect(result.finalText, startsWith('Better not: 12.3 mm of rain'));
    expect(result.finalText, contains('Mix in 16 litres of water: 10 g'));
    final input = jsonDecode(model.requests.first.input) as Map;
    final facts = input['facts'] as String;
    expect(facts, contains('Farm practices: '));
    expect(facts, contains('rain 12.3 mm'));
    expect(facts, endsWith(productsBelow));
    for (final hidden in ['Buprofezin', '16 litres', '5 /hill', 'Source']) {
      expect(facts, isNot(contains(hidden)));
    }
  });

  test('a rewording model is not called when a finding holds a dose', () async {
    final result = await check(
      snapshotOf({'t1': cloud(_pest)}),
      wrap: (gate) =>
          SlmFinalizer(inference: FakeInference([]), evidenceGate: gate),
    );
    expect(result.finalText, contains('Buprofezin 10% WP'));
  });

  test('a changed dose is refused', () {
    final snapshot = snapshotOf({'t1': cloud(_pest)});
    final draft = TemplateSynthesizer().compose(
      snapshot: snapshot,
      gaps: const [],
      locale: 'en',
      now: _now,
    );
    Verdict judged(Draft draft) => const DeterministicJudge().evaluate(
      JudgeInput(
        draft: draft,
        snapshot: snapshot,
        gaps: const [],
        now: _now,
        language: 'en',
      ),
    );
    expect(judged(draft).decision, JudgeDecision.pass);
    final changed = Draft(
      text: draft.text.replaceFirst('200 g to 240 g', '200 g to 340 g'),
      language: 'en',
      templateVersion: draft.templateVersion,
      claims: draft.claims,
    );
    expect(judged(changed).decision, JudgeDecision.abstain);
  });

  test('kinds, fields and safety values that are new still work', () async {
    final result = await check(
      snapshotOf({
        't1': cloud(
          _pest,
          findings: [
            finding('F1', kind: 'moon_phase', text: 'It is a full moon.'),
            finding('F2', kind: 'mixture', safety: 'later', text: 'Mix 3 g.'),
          ],
        ),
      }),
    );
    expect(result.decision, JudgeDecision.pass);
    expect(result.finalText, contains('\nOfficial amounts for aphids:\n- Mix'));
    expect(result.finalText, startsWith('It is a full moon.'));
  });

  test('a condition is always shown with its text', () async {
    final result = await check(
      snapshotOf({
        't1': cloud(
          _pest,
          findings: [finding('F1', condition: 'Only if it is aphids')],
        ),
      }),
    );
    expect(result.finalText, contains('Only if it is aphids: Do this.'));
  });

  group('selection', () {
    List<Finding> products(int count) => [
      for (var i = 0; i < count; i++)
        finding(
          'F${i + 1}',
          kind: chemicalControlKind,
          safety: 'dose',
          text: 'Product$i 10% WP. ${'Rate. ' * 20}',
        ),
    ];

    test('shows three of fourteen products and says so', () async {
      final result = await check(
        snapshotOf({'t1': cloud(_pest, findings: products(14))}),
      );
      expect(result.decision, JudgeDecision.pass);
      expect(result.finalText, contains('(showing 3 of 14)'));
      expect('\n- '.allMatches(result.finalText!), hasLength(3));
    });

    test('never shows part of a fertilizer schedule', () {
      final steps = [
        for (var i = 0; i < 17; i++)
          finding(
            'F${i + 1}',
            kind: 'fertilizer',
            safety: 'dose',
            text: 'Step $i. ${'More. ' * 30}',
          ),
      ];
      final shown = selectFindings([
        finding('F18', kind: 'region', text: 'Dry zone.'),
        ...steps,
      ]);
      expect(shown.findings.single.kind, 'region');
      expect(shown.shortened, isTrue);
    });

    test('drops details before anything else', () {
      final shown = selectFindings([
        for (var i = 0; i < 6; i++)
          finding('F${i + 1}', text: 'x' * 500, importance: 'detail'),
        finding('F7', text: 'y' * 500),
      ]);
      expect(shown.findings.first.id, 'F7');
      expect(shown.shortened, isFalse);
    });

    test('never shows a restricted pesticide', () {
      final shown = selectFindings([
        finding('F1', text: 'Spray carbofuran.'),
        finding('F2'),
      ]);
      expect(shown.findings.single.id, 'F2');
    });
  });

  test('no dose is shown while a linked pest is not settled', () async {
    final open = cloud(
      _pest,
      findings: [
        finding('F1', kind: howToConfirmKind, text: 'Look for wings.'),
      ],
      gaps: ['pest.uncertain'],
    );
    Future<FinalizationProposal> with_(List<String> dependencies) => check(
      snapshotOf(
        {'t1': open, 't2': cloud(_pest, taskId: 't2')},
        tasks: [
          record('t1', TaskState.partial),
          record('t2', TaskState.succeeded, dependencies: dependencies),
        ],
      ),
    );

    expect((await with_(['t1'])).finalText, isNot(contains('Buprofezin')));
    expect((await with_([])).finalText, contains('Buprofezin'));
  });
}
