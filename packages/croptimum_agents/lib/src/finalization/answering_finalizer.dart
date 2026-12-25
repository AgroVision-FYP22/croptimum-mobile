import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../safety/dose_lines.dart';
import 'answering_prompts.dart';
import 'deterministic_finalizer.dart';
import 'facts_for_model.dart';
import 'unsupported_answer.dart';

/// Answers the farmer's question from the checked facts, and shows those facts
/// unchanged below the answer.
///
/// 1. The evidence gate writes and checks the facts. No model is involved.
/// 2. The Synthesizer reads the question and those facts, without the amounts
///    and shortened to what fits ([factsForModel]). It writes a direct answer of
///    at most three sentences, or says the facts do not hold one.
/// 3. Fixed rules refuse numbers, amounts and products of its own.
/// 4. The Judge decides whether the facts support what is left.
///
/// The model adds text and never removes any. Whatever goes wrong after step 1
/// leaves the checked facts as the answer, so a turn is never worse than
/// without a model.
class AnsweringFinalizer implements WorkflowFinalizer {
  AnsweringFinalizer({
    required this.question,
    required this.inference,
    required this.evidenceGate,
    this.prompts = const AnsweringPrompts(),
    this.onAttempt,
  });

  /// What the farmer asked, as written.
  final String question;
  final SlmInference inference;
  final WorkflowFinalizer evidenceGate;
  final AnsweringPrompts prompts;

  /// Told how each turn ended, for evaluation. It must not throw.
  final void Function(AnswerAttempt attempt)? onAttempt;

  static const maxAnswerTokens = 128;

  /// The longest question the model is given, in characters.
  static const maxQuestionLength = 500;

  /// Kept free before the turn's deadline, so that the checked facts can still
  /// be delivered when a model call runs out of time.
  static const reserve = Duration(seconds: 1);

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final gate = await evidenceGate.synthesizeAndJudge(
      snapshot: snapshot,
      gaps: gaps,
      locale: locale,
      deadline: deadline,
      cancellation: cancellation,
    );
    if (gate.decision != JudgeDecision.pass) return gate;

    final facts = gate.finalText!;
    final doseLines = doseLinesOf(snapshot);
    final attempt = await _attempt(
      facts: factsForModel(
        question: question,
        byTask: gate is CheckedFacts ? gate.byTask : [facts],
        doseLines: doseLines,
      ),
      doseLines: doseLines,
      locale: locale,
      deadline: deadline.subtract(reserve),
      cancellation: cancellation,
    );
    onAttempt?.call(attempt);
    if (attempt.outcome != AnswerOutcome.answered) return gate;
    return FinalizationProposal(
      decision: JudgeDecision.pass,
      finalText: '${attempt.answer}\n\n$facts',
    );
  }

  Future<AnswerAttempt> _attempt({
    required String facts,
    required List<String> doseLines,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final asked = question.trim();
    // Both prompts and every rule are English only.
    if (asked.isEmpty ||
        asked.length > maxQuestionLength ||
        !locale.toLowerCase().startsWith('en')) {
      return const AnswerAttempt(AnswerOutcome.notTried);
    }
    final signal = SlmCancellation();
    unawaited(cancellation.then((_) => signal.cancel()));
    try {
      final draft = await _infer(
        role: SlmRole.synthesizer,
        instructions: prompts.synthesizer,
        examples: prompts.synthesizerExamples,
        input: AnsweringPrompts.synthesizerInput(asked, facts),
        limit: maxAnswerTokens,
        deadline: deadline,
        signal: signal,
      );
      if (draft == null) return const AnswerAttempt(AnswerOutcome.modelFailed);
      final answer = draft.trim();
      if (AnsweringPrompts.saysNotInFacts(answer)) {
        return const AnswerAttempt(AnswerOutcome.notInFacts);
      }
      final fault = answerFault(
        question: asked,
        facts: facts,
        answer: answer,
        doseLines: doseLines,
      );
      if (fault != null) {
        return AnswerAttempt(
          AnswerOutcome.refusedByRules,
          answer: answer,
          fault: fault,
        );
      }
      final verdict = await _infer(
        role: SlmRole.judge,
        instructions: prompts.judge,
        examples: prompts.judgeExamples,
        input: AnsweringPrompts.judgeInput(asked, facts, answer),
        limit: 8,
        deadline: deadline,
        signal: signal,
        grammar: _judgeGrammar,
      );
      return AnswerAttempt(switch (verdict?.trim()) {
        'PASS' => AnswerOutcome.answered,
        'ABSTAIN' => AnswerOutcome.refusedByJudge,
        _ => AnswerOutcome.modelFailed,
      }, answer: answer);
    } on Exception {
      return const AnswerAttempt(AnswerOutcome.modelFailed);
    }
  }

  static const _judgeGrammar = 'root ::= "PASS" | "ABSTAIN"';

  Future<String?> _infer({
    required SlmRole role,
    required String instructions,
    required List<SlmExample> examples,
    required String input,
    required int limit,
    required DateTime deadline,
    required SlmCancellation signal,
    String? grammar,
  }) async {
    final remaining = deadline.difference(DateTime.now());
    if (signal.isCancelled || remaining <= Duration.zero) return null;
    final result =
        await Future.any<SlmResult?>([
          inference.infer(
            SlmRequest(
              role: role,
              instructions: instructions,
              fixedInstructionPrefix: instructions,
              examples: examples,
              input: input,
              maxOutputTokens: limit,
              outputGrammar: grammar,
              timeout: remaining,
              cancellation: signal,
            ),
          ),
          signal.onCancel.first.then<SlmResult?>((_) => null),
        ]).timeout(
          remaining,
          onTimeout: () {
            signal.cancel();
            return null;
          },
        );
    return result is SlmSuccess ? result.output : null;
  }
}

enum AnswerOutcome {
  /// The direct answer is shown above the facts.
  answered,

  /// The model said that the facts do not answer the question.
  notInFacts,
  refusedByRules,
  refusedByJudge,

  /// No reply, or none in time.
  modelFailed,

  /// No question, a very long one, or a language the prompts do not cover.
  notTried,
}

/// How one direct answer ended. In every case but [AnswerOutcome.answered] the
/// farmer reads the checked facts alone.
final class AnswerAttempt {
  const AnswerAttempt(this.outcome, {this.answer, this.fault});

  final AnswerOutcome outcome;
  final String? answer;
  final AnswerFault? fault;
}
