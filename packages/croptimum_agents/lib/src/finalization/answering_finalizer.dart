import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'answer_stages.dart';
import 'answering_prompts.dart';
import 'unsupported_answer.dart';

/// Answers the farmer's question from the checked facts, and shows those facts
/// unchanged below the answer.
///
/// 1. The evidence gate writes and checks the facts. No model is involved.
/// 2. The Synthesizer reads the question and those facts, without the amounts
///    and shortened to what fits ([AnswerMaterial]). It writes a direct answer of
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
    final attempt = await _attempt(
      AnswerMaterial.of(question: question, gate: gate, snapshot: snapshot),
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

  Future<AnswerAttempt> _attempt(
    AnswerMaterial material, {
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    if (material.unreadableIn(locale) != null) {
      return const AnswerAttempt(AnswerOutcome.notTried);
    }
    final draft = await LocalAnswerSynthesizer(
      inference,
      prompts: prompts,
    ).write(material, deadline: deadline, cancellation: cancellation);
    final answer = draft.value;
    if (answer == null) return const AnswerAttempt(AnswerOutcome.modelFailed);
    if (AnsweringPrompts.saysNotInFacts(answer)) {
      return const AnswerAttempt(AnswerOutcome.notInFacts);
    }
    final fault = answerFault(
      question: material.question,
      facts: material.facts,
      answer: answer,
      doseLines: material.doseLines,
    );
    if (fault != null) {
      return AnswerAttempt(
        AnswerOutcome.refusedByRules,
        answer: answer,
        fault: fault,
      );
    }
    final verdict = await LocalAnswerJudge(
      inference,
      prompts: prompts,
    ).judge(material, answer, deadline: deadline, cancellation: cancellation);
    return AnswerAttempt(switch (verdict.value) {
      JudgeDecision.pass => AnswerOutcome.answered,
      JudgeDecision.abstain => AnswerOutcome.refusedByJudge,
      _ => AnswerOutcome.modelFailed,
    }, answer: answer);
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
