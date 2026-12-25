// Runs questions through the real workers, templates, evidence gate and
// `AnsweringFinalizer`, with the model behind a llama.cpp server.
//
//   dart run evaluation/slm/answer_eval/answer_eval.dart SERVER OUT.jsonl
//   dart run evaluation/slm/answer_eval/answer_eval.dart SERVER OUT.jsonl PAIRS.jsonl
//
// With PAIRS, only the Judge runs, on answers whose right verdict is known.
//   dart run evaluation/slm/answer_eval/answer_eval.dart facts OUT.jsonl
//   dart run evaluation/slm/answer_eval/answer_eval.dart rules OUT.jsonl IN.jsonl
//
// `facts` writes what the model would read for each question. `rules` writes
// the fault of each answer of IN, to compare a copy of the rules with the app;
// `pick OUT.jsonl IN.jsonl` does the same for the choice of sentences.
//
// Needs knowledge_packs/build/disease. Run it from the repository root.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';

import '../../../packages/croptimum_agents/test/disease/disease_support.dart';
import '../../../packages/croptimum_agents/test/fakes/recording_diagnostic_sink.dart';
import '../../../packages/croptimum_agents/test/support/snapshot_support.dart';
import '../../../packages/croptimum_agents/test/support/weather_support.dart';
import '../planner_eval/http_slm_inference.dart';

const _pack = 'knowledge_packs/build/disease';
const _questions = String.fromEnvironment(
  'QUESTIONS',
  defaultValue: 'evaluation/slm/answer_eval/questions.jsonl',
);

Future<void> main(List<String> args) async {
  if (args[0] == 'rules') {
    final out = File(args[1]).openWrite();
    for (final item in _read(args[2])) {
      final fault = answerFault(
        question: item['question']! as String,
        facts: item['facts']! as String,
        answer: item['answer']! as String,
      );
      out.writeln(
        jsonEncode({
          ...item,
          'fault': fault?.name,
          'judgeInput': AnsweringPrompts.judgeInput(
            item['question']! as String,
            item['facts']! as String,
            item['answer']! as String,
          ),
        }),
      );
    }
    await out.close();
    return;
  }
  if (args[0] == 'pick') {
    File(args[1]).writeAsStringSync(
      [
        for (final item in _read(args[2]))
          jsonEncode({
            ...item,
            'picked': pickFacts(item['question']! as String, [
              for (final task in item['tasks']! as List)
                (task as List).cast<String>(),
            ], item['max']! as int),
          }),
      ].join('\n'),
    );
    return;
  }
  final model = HttpSlmInference(
    endpoint: Uri.parse(args[0] == 'facts' ? 'http://localhost' : args[0]),
  );
  final pack = await DiseasePack.open(
    '$_pack/disease_pack.sqlite',
    '$_pack/manifest.json',
  );
  final disease = diseaseRegistration(
    services: DiseaseServices(
      knowledge: SqliteDiseaseKnowledge(pack),
      diagnostics: RecordingDiagnosticSink(),
    ),
    clock: () => testNow,
  );
  final gate = DeterministicFinalizer(
    synthesizer: TemplateSynthesizer(
      renderers: const [WeatherFindingRenderer(), DiseaseFindingRenderer()],
    ),
    judgeConfig: const JudgeConfig(
      payloadViews: [WeatherPayloadView(), DiseasePayloadView()],
    ),
    clock: () => testNow,
  );

  // One result for each worker that the question needs.
  Future<Map<String, TaskOutcome>> work(Map<String, Object?> item) async {
    final results = [
      for (final name in item['cloud'] as List? ?? const [])
        _cloud(name as String),
      if (item['crop'] case final String crop)
        await disease.runner.run(nameTask(item['q']! as String, crop: crop)),
      if (item['rain'] != null)
        await weatherResult(
          http: FakeHttp(
            forecast: ok(
              openMeteoBody(
                rain: item['rain'],
                low: item['low'],
                high: item['high'],
              ),
            ),
          ),
        ),
    ];
    return {for (final (i, result) in results.indexed) 't${i + 1}': result};
  }

  final pairs = args.length > 2 ? _read(args[2]) : null;
  final out = File(args[1]).openWrite();
  for (final item in _read(_questions)) {
    final snapshot = snapshotOf({
      for (final MapEntry(key: id, :value) in (await work(item)).entries)
        id: _asTask(id, value),
    });
    Future<FinalizationProposal> finish(WorkflowFinalizer finalizer) =>
        finalizer.synthesizeAndJudge(
          snapshot: snapshot,
          gaps: const [],
          locale: 'en-LK',
          // The gate measures the deadline on the test clock and the model on
          // the real one, so it must be later than both.
          deadline: _later(
            DateTime.now(),
            testNow,
          ).add(const Duration(minutes: 2)),
          cancellation: Completer<void>().future,
        );
    final checked = await finish(gate);
    final facts = checked.finalText ?? checked.safeReason!;

    final read = factsForModel(
      question: item['q']! as String,
      byTask: checked is CheckedFacts ? checked.byTask : [facts],
      doseLines: doseLinesOf(snapshot),
    );
    if (args[0] == 'facts') {
      if (checked.decision == JudgeDecision.pass) {
        out.writeln(jsonEncode({...item, 'facts': read}));
      }
      continue;
    }
    if (pairs != null) {
      for (final pair in pairs.where((pair) => pair['id'] == item['id'])) {
        const prompts = AnsweringPrompts();
        final reply = await model.infer(
          SlmRequest(
            role: SlmRole.judge,
            instructions: prompts.judge,
            examples: prompts.judgeExamples,
            input: AnsweringPrompts.judgeInput(
              item['q']! as String,
              read,
              pair['answer']! as String,
            ),
            maxOutputTokens: 8,
            outputGrammar: 'root ::= "PASS" | "ABSTAIN"',
          ),
        );
        out.writeln(
          jsonEncode({
            ...pair,
            'verdict': reply is SlmSuccess ? reply.output.trim() : 'ERROR',
          }),
        );
      }
      continue;
    }

    AnswerAttempt? attempt;
    final watch = Stopwatch()..start();
    await finish(
      AnsweringFinalizer(
        question: item['q']! as String,
        inference: model,
        evidenceGate: gate,
        onAttempt: (value) => attempt = value,
      ),
    );
    out.writeln(
      jsonEncode({
        ...item,
        'outcome': attempt?.outcome.name ?? 'gate_${checked.decision.name}',
        'fault': attempt?.fault?.name,
        'answer': attempt?.answer,
        'ms': watch.elapsedMilliseconds,
        'facts': facts,
      }),
    );
  }
  await out.close();
  pack.close();
}

/// [result] as the result of task [id], so that two workers can answer once.
TaskOutcome _asTask(String id, TaskOutcome result) {
  final old = result.correlation;
  return TaskOutcome(
    correlation: TaskCorrelation(
      turnId: old.turnId,
      revision: old.revision,
      taskId: id,
      invocationId: old.invocationId,
      requestId: old.requestId,
      attempt: old.attempt,
      operationId: old.operationId,
      implementationId: old.implementationId,
      site: old.site,
      inputDigest: old.inputDigest,
      contractVersion: old.contractVersion,
      policyVersion: old.policyVersion,
    ),
    status: result.status,
    payload: result.payload,
    findings: result.findings,
    evidence: result.evidence,
    gaps: result.gaps,
    outputDigest: result.outputDigest,
    producedAt: result.producedAt,
    implementationVersion: result.implementationVersion,
  );
}

/// A real answer of the cloud, moved to the test clock.
TaskOutcome _cloud(String name) {
  final shift = testNow.difference(DateTime.utc(2026, 12, 25, 7));
  final json = jsonDecode(
    File(
      'packages/croptimum_contracts/test/fixtures/edge_handle/'
      'task-result.$name.json',
    ).readAsStringSync(),
  ) as Map<String, Object?>;
  final gaps = (json['gaps']! as List).cast<String>();
  return TaskOutcome(
    correlation: TaskCorrelation(
      turnId: 'turn-1',
      revision: 1,
      taskId: 't1',
      invocationId: 'cloud',
      requestId: 'cloud',
      attempt: 1,
      operationId: OperationId((json['correlation']! as Map)['op'] as String),
      implementationId: 'cloud',
      site: ExecutionSite.cloud,
      inputDigest: 'digest',
      contractVersion: 1,
      policyVersion: 'policy-1',
    ),
    status: gaps.isEmpty
        ? TaskResultStatus.succeeded
        : TaskResultStatus.partial,
    findings: [for (final f in json['findings']! as List) Finding.fromJson(f)],
    evidence: [
      for (final e in json['evidence']! as List)
        EvidenceReference.fromJson({
          ...e as Map<String, Object?>,
          for (final key in ['retrievedAt', 'issuedAt', 'validUntil'])
            if (e[key] case final String time)
              key: DateTime.parse(time).add(shift).toIso8601String(),
        }),
    ],
    gaps: gaps,
    outputDigest: 'cloud',
    producedAt: testNow,
    implementationVersion: 'cloud',
  );
}

DateTime _later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;

List<Map<String, Object?>> _read(String path) => [
  for (final line in File(path).readAsLinesSync())
    if (line.trim().isNotEmpty) jsonDecode(line) as Map<String, Object?>,
];
