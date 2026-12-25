import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/snapshot_support.dart';
import 'slm_finalizer_test.dart' show FakeInference, Gate, WaitingInference;

const _metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);
const _facts =
    'Cause: The fungus lives in wet soil for 3 years.\n'
    'Source: Guide (2026-01-09).';
const _good = 'The fungus stays in wet soil, so it can come back.';

SlmResult _says(String text) => SlmSuccess(text, _metrics);
const _failed = SlmFailure(SlmFailureReason.runtimeFailure, _metrics);

void main() {
  final attempts = <AnswerAttempt>[];
  setUp(attempts.clear);

  Future<FinalizationProposal> run(
    SlmInference model, {
    String question = 'Why does it come back?',
    String locale = 'en-LK',
    FinalizationProposal? gate,
    Duration budget = const Duration(seconds: 10),
    Future<void>? cancellation,
  }) =>
      AnsweringFinalizer(
        question: question,
        inference: model,
        evidenceGate: Gate(
          gate ??
              FinalizationProposal(
                decision: JudgeDecision.pass,
                finalText: _facts,
              ),
        ),
        onAttempt: attempts.add,
      ).synthesizeAndJudge(
        snapshot: snapshotOf(const {}),
        gaps: const [],
        locale: locale,
        deadline: DateTime.now().add(budget),
        cancellation: cancellation ?? Completer<void>().future,
      );

  test('shows the answer above the unchanged facts', () async {
    final model = FakeInference([_says(_good), _says('PASS')]);
    final result = await run(model);

    expect(result.decision, JudgeDecision.pass);
    expect(result.finalText, '$_good\n\n$_facts');
    expect(attempts.single.outcome, AnswerOutcome.answered);
    for (final request in model.requests) {
      expect(request.input, contains('Why does it come back?'));
      expect(request.input, contains('wet soil'));
      expect(request.fixedInstructionPrefix, request.instructions);
    }
    expect(model.requests.last.input, contains(_good));
  });

  final fallbacks = <String, (List<SlmResult>, AnswerOutcome)>{
    'the model fails': ([_failed], AnswerOutcome.modelFailed),
    'the facts hold no answer': (
      [_says('Not in facts.')],
      AnswerOutcome.notInFacts,
    ),
    'a rule refuses the answer': (
      [_says('It stays for 9 years.')],
      AnswerOutcome.refusedByRules,
    ),
    'the Judge refuses the answer': (
      [_says(_good), _says('ABSTAIN')],
      AnswerOutcome.refusedByJudge,
    ),
    'the Judge fails': ([_says(_good), _failed], AnswerOutcome.modelFailed),
    'the Judge says something else': (
      [_says(_good), _says('MAYBE')],
      AnswerOutcome.modelFailed,
    ),
  };
  for (final MapEntry(key: name, value: (replies, outcome))
      in fallbacks.entries) {
    test('gives the facts alone when $name', () async {
      final model = FakeInference([...replies]);
      final result = await run(model);

      expect(result.decision, JudgeDecision.pass);
      expect(result.finalText, _facts);
      expect(attempts.single.outcome, outcome);
      expect(model.outputs, isEmpty);
    });
  }

  test('gives the facts before the deadline when the model hangs', () async {
    final watch = Stopwatch()..start();
    final result = await run(
      WaitingInference(),
      budget: AnsweringFinalizer.reserve + const Duration(milliseconds: 200),
    );

    expect(result.finalText, _facts);
    expect(watch.elapsed, lessThan(AnsweringFinalizer.reserve));
    expect(attempts.single.outcome, AnswerOutcome.modelFailed);
  });

  test('stops the model when the turn is cancelled', () async {
    final model = WaitingInference();
    final cancel = Completer<void>();
    final result = run(model, cancellation: cancel.future);
    final request = await model.started.future;
    cancel.complete();
    await result;

    expect(request.cancellation!.isCancelled, isTrue);
  });

  test('does not call the model without a question or in Sinhala', () async {
    for (final (question, locale) in [(' ', 'en-LK'), ('Why?', 'si-LK')]) {
      final result = await run(
        FakeInference([]),
        question: question,
        locale: locale,
      );
      expect(result.finalText, _facts);
      expect(attempts.removeLast().outcome, AnswerOutcome.notTried);
    }
  });

  test('keeps a refusal of the evidence gate', () async {
    final refused = FinalizationProposal(
      decision: JudgeDecision.abstain,
      safeReason: 'Expired.',
    );
    expect(await run(FakeInference([]), gate: refused), same(refused));
  });

  test('the trained prompts match the training packs', () {
    final file = jsonDecode(
      File('test/finalization/trained_answering_prompts.json')
          .readAsStringSync(),
    );
    expect(file, {
      'synthesizer': AnsweringPrompts.trainedSynthesizer,
      'judge': AnsweringPrompts.trainedJudge,
    });
  });

  group('the rules', () {
    AnswerFault? fault(String answer, {List<String> products = const []}) =>
        answerFault(
          question: 'Is 5 days enough?',
          facts: '$_facts\n- Testazole 10% WP: 20 g in 16 L',
          answer: answer,
          doseLines: products,
        );

    test('accept reasoning in new words', () {
      expect(fault('Wet ground keeps it alive, so drain the field.'), isNull);
      expect(fault('It can live for 3 years, so 5 days is short.'), isNull);
    });

    test('refuse what a model must not say', () {
      final wrong = {
        '': AnswerFault.empty,
        'One. Two. Three. Four.': AnswerFault.tooLong,
        'It stays in the': AnswerFault.cutOff,
        'It stays in the පස.': AnswerFault.otherScript,
        'It stays for 9 years.': AnswerFault.newNumber,
        'Use 20 g for each tank.': AnswerFault.amount,
        'Spray mancozeb on it.': AnswerFault.product,
        'This definitely works.': AnswerFault.promise,
        'Insects carry it.': AnswerFault.newTopic,
        'It is worst in August.': AnswerFault.newTopic,
      };
      for (final MapEntry(key: answer, value: expected) in wrong.entries) {
        expect(fault(answer), expected, reason: answer);
      }
    });

    test('refuse a product of the lines below', () {
      const line = 'Goodfarm 10% WP: 20 g in 16 L';
      expect(
        fault('Use goodfarm on it.', products: [line]),
        AnswerFault.product,
      );
      // The second of two, and one whose strength follows a remark.
      for (final (name, row) in [
        ('Otherfarm', 'Goodfarm 64% + Otherfarm* 8% WP: 20 g'),
        ('Buprofezin', 'Only if it is hoppers: Buprofezin 10% WP. 10 g'),
      ]) {
        expect(fault('Use $name on it.', products: [row]), AnswerFault.product);
      }
      // Words of a note are not products.
      expect(
        fault('Apply less water.', products: ['Apply it only in dry soil.']),
        isNull,
      );
    });
  });
}
