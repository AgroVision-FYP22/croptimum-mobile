import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/snapshot_support.dart';

const metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);

class FakeInference implements SlmInference {
  FakeInference(this.outputs);
  final List<SlmResult> outputs;
  final requests = <SlmRequest>[];
  @override
  Future<SlmResult> infer(SlmRequest request) async {
    requests.add(request);
    return outputs.removeAt(0);
  }
}

class Gate implements WorkflowFinalizer {
  Gate(this.proposal);
  final FinalizationProposal proposal;
  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async => proposal;
}

class WaitingInference implements SlmInference {
  final started = Completer<SlmRequest>();
  @override
  Future<SlmResult> infer(SlmRequest request) {
    started.complete(request);
    return Completer<SlmResult>().future;
  }
}

void main() {
  final pass = FinalizationProposal(
    decision: JudgeDecision.pass,
    finalText: 'Rain: 3 mm.',
  );
  Future<FinalizationProposal> run(SlmFinalizer f) => f.synthesizeAndJudge(
    snapshot: snapshotOf(const {}),
    gaps: const [],
    locale: 'en-LK',
    deadline: DateTime.now().add(const Duration(seconds: 10)),
    cancellation: Completer<void>().future,
  );

  test(
    'uses separate cached roles and returns a semantically approved draft',
    () async {
      final model = FakeInference([
        const SlmSuccess('Rain is 3 mm.', metrics),
        const SlmSuccess('PASS', metrics),
      ]);
      final result = await run(
        SlmFinalizer(inference: model, evidenceGate: Gate(pass)),
      );
      expect(result.finalText, 'Rain is 3 mm.');
      expect(model.requests.map((r) => r.role), [
        SlmRole.synthesizer,
        SlmRole.judge,
      ]);
      for (final request in model.requests) {
        expect(request.fixedInstructionPrefix, request.instructions);
      }
      expect(model.requests.last.input, contains('Rain is 3 mm.'));
    },
  );

  test('the trained prompts match the training code', () {
    final file = jsonDecode(
      File('test/finalization/trained_prompts.json').readAsStringSync(),
    ) as Map<String, Object?>;
    expect(file['synthesizer'], {
      'short': synthesizerTrainedShortPrompt,
      'long': synthesizerTrainedLongPrompt,
    });
    expect(file['judge'], {
      'short': SlmFinalizer.judgeInstructions,
      'long': judgeTrainedLongPrompt,
    });
  });

  test('each stage uses the prompt it was given', () async {
    final model = FakeInference([
      const SlmSuccess('Rain is 3 mm.', metrics),
      const SlmSuccess('PASS', metrics),
    ]);
    await run(
      SlmFinalizer(
        inference: model,
        evidenceGate: Gate(pass),
        prompts: const FinalizerPrompts(synthesizer: 's', judge: 'j'),
      ),
    );
    expect(model.requests.map((r) => r.instructions), ['s', 'j']);
    expect(model.requests.map((r) => r.fixedInstructionPrefix), ['s', 'j']);
  });

  test('refuses invalid or negative semantic verdicts', () async {
    for (final verdict in ['ABSTAIN', 'PASS extra', '']) {
      final model = FakeInference([
        const SlmSuccess('Rain is 3 mm.', metrics),
        SlmSuccess(verdict, metrics),
      ]);
      expect(
        (await run(SlmFinalizer(inference: model, evidenceGate: Gate(pass))))
            .decision,
        JudgeDecision.abstain,
      );
    }
  });

  test('delivers the checked text when the rewording drops a result', () async {
    final checked = FinalizationProposal(
      decision: JudgeDecision.pass,
      finalText: 'Forecast rain: 2.6 mm.\nBasal: Urea 75, TSP 100.',
    );
    for (final draft in ['Forecast rain: 2.6 mm.', '', 'x' * 5000]) {
      final model = FakeInference([SlmSuccess(draft, metrics)]);
      final result = await run(
        SlmFinalizer(inference: model, evidenceGate: Gate(checked)),
      );
      expect(result.decision, JudgeDecision.pass);
      expect(result.finalText, checked.finalText);
      expect(model.requests.map((r) => r.role), [
        SlmRole.synthesizer,
      ], reason: 'nothing is left for the Judge to compare');
    }
  });

  test('delivers the checked text when the rewording adds a fact', () async {
    final checked = FinalizationProposal(
      decision: JudgeDecision.pass,
      finalText: 'Your soil is below that range.\nSeedlings: 4 weeks.',
    );
    final model = FakeInference([
      const SlmSuccess(
        'Your soil is below that range. Seedlings: 4 weeks after germination.',
        metrics,
      ),
    ]);
    final result = await run(
      SlmFinalizer(inference: model, evidenceGate: Gate(checked)),
    );
    expect(result.decision, JudgeDecision.pass);
    expect(result.finalText, checked.finalText);
    expect(model.requests, hasLength(1), reason: 'the Judge is not asked');
  });

  test('leaves room for an answer with two long findings', () async {
    final model = FakeInference([const SlmSuccess('', metrics)]);
    await run(SlmFinalizer(inference: model, evidenceGate: Gate(pass)));
    expect(
      model.requests.single.maxOutputTokens,
      SlmFinalizer.maxSynthesisTokens,
    );
  });

  test(
    'does not let the model override the deterministic evidence gate',
    () async {
      final model = FakeInference([]);
      final gate = Gate(
        FinalizationProposal(
          decision: JudgeDecision.revise,
          taskIdsToRevise: {'t1'},
        ),
      );
      final result = await run(
        SlmFinalizer(inference: model, evidenceGate: gate),
      );
      expect(result.decision, JudgeDecision.revise);
      expect(model.requests, isEmpty);
    },
  );

  test('abstains when synthesis fails', () async {
    final model = FakeInference([
      const SlmFailure(SlmFailureReason.unavailable, metrics),
    ]);
    final result = await run(
      SlmFinalizer(inference: model, evidenceGate: Gate(pass)),
    );
    expect(result.decision, JudgeDecision.abstain);
    expect(model.requests.length, 1);
  });

  test('cancellation interrupts an in-flight synthesis', () async {
    final model = WaitingInference();
    final cancel = Completer<void>();
    final result = SlmFinalizer(inference: model, evidenceGate: Gate(pass))
        .synthesizeAndJudge(
          snapshot: snapshotOf(const {}),
          gaps: const [],
          locale: 'en-LK',
          deadline: DateTime.now().add(const Duration(seconds: 10)),
          cancellation: cancel.future,
        );
    final request = await model.started.future;
    cancel.complete();
    expect((await result).decision, JudgeDecision.abstain);
    expect(request.cancellation!.isCancelled, isTrue);
  });
}
