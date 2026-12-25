import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../safety/dose_lines.dart';
import 'answering_prompts.dart';
import 'deterministic_finalizer.dart';
import 'facts_for_model.dart';

/// What the phone's Synthesizer and Judge both read about one question.
final class AnswerMaterial {
  const AnswerMaterial({
    required this.question,
    required this.facts,
    this.doseLines = const [],
  });

  /// From the checked answer [gate] of [snapshot], which must have passed.
  factory AnswerMaterial.of({
    required String question,
    required FinalizationProposal gate,
    required WorkflowSnapshot snapshot,
  }) {
    final doseLines = doseLinesOf(snapshot);
    return AnswerMaterial(
      question: question.trim(),
      facts: factsForModel(
        question: question,
        byTask: gate is CheckedFacts ? gate.byTask : [gate.finalText!],
        doseLines: doseLines,
      ),
      doseLines: doseLines,
    );
  }

  final String question;

  /// The checked facts, without amounts and shortened to what fits.
  final String facts;
  final List<String> doseLines;

  /// The longest question the model is given, in characters.
  static const maxQuestionLength = 500;

  /// Why the phone's models cannot work on this in [locale], or null when they
  /// can. Both prompts and every rule are English only.
  String? unreadableIn(String locale) {
    if (question.isEmpty) return 'there is no question';
    if (question.length > maxQuestionLength) return 'the question is too long';
    if (!locale.toLowerCase().startsWith('en')) {
      return 'the phone models read English only';
    }
    return null;
  }
}

/// What a stage said, or why it said nothing.
final class StageReply<T extends Object> {
  const StageReply.said(T this.value) : problem = null;
  const StageReply.failed(String this.problem) : value = null;

  final T? value;
  final String? problem;
}

/// The phone's Synthesizer: one short direct answer, not checked by anyone.
final class LocalAnswerSynthesizer {
  const LocalAnswerSynthesizer(
    this.inference, {
    this.prompts = const AnsweringPrompts(),
  });

  final SlmInference inference;
  final AnsweringPrompts prompts;

  static const maxAnswerTokens = 128;

  /// The text may be [AnsweringPrompts.notInFacts].
  Future<StageReply<String>> write(
    AnswerMaterial material, {
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final reply = await _infer(
      inference,
      role: SlmRole.synthesizer,
      instructions: prompts.synthesizer,
      examples: prompts.synthesizerExamples,
      input: AnsweringPrompts.synthesizerInput(
        material.question,
        material.facts,
      ),
      limit: maxAnswerTokens,
      deadline: deadline,
      cancellation: cancellation,
    );
    final text = reply.value;
    return text == null ? reply : StageReply.said(text.trim());
  }
}

/// The phone's Judge: whether the facts support an answer, whoever wrote it. It
/// gives no reason.
final class LocalAnswerJudge {
  const LocalAnswerJudge(
    this.inference, {
    this.prompts = const AnsweringPrompts(),
  });

  final SlmInference inference;
  final AnsweringPrompts prompts;

  static const _grammar = 'root ::= "PASS" | "ABSTAIN"';

  /// [JudgeDecision.pass] or [JudgeDecision.abstain].
  Future<StageReply<JudgeDecision>> judge(
    AnswerMaterial material,
    String answer, {
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final reply = await _infer(
      inference,
      role: SlmRole.judge,
      instructions: prompts.judge,
      examples: prompts.judgeExamples,
      input: AnsweringPrompts.judgeInput(
        material.question,
        material.facts,
        answer,
      ),
      limit: 8,
      deadline: deadline,
      cancellation: cancellation,
      grammar: _grammar,
    );
    return switch (reply.value?.trim()) {
      'PASS' => const StageReply.said(JudgeDecision.pass),
      'ABSTAIN' => const StageReply.said(JudgeDecision.abstain),
      _ => StageReply.failed(reply.problem ?? 'the reply is not a verdict'),
    };
  }
}

Future<StageReply<String>> _infer(
  SlmInference inference, {
  required SlmRole role,
  required String instructions,
  required List<SlmExample> examples,
  required String input,
  required int limit,
  required DateTime deadline,
  required Future<void> cancellation,
  String? grammar,
}) async {
  final signal = SlmCancellation();
  unawaited(cancellation.then((_) => signal.cancel()));
  // Lets a cancellation that has already happened be seen.
  await null;
  final remaining = deadline.difference(DateTime.now());
  if (signal.isCancelled) return const StageReply.failed('cancelled');
  if (remaining <= Duration.zero) {
    return const StageReply.failed('no time was left');
  }
  try {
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
    return switch (result) {
      SlmSuccess(:final output) => StageReply.said(output),
      SlmFailure(:final reason) => StageReply.failed(
        'the model failed (${reason.name})',
      ),
      null => const StageReply.failed('the model did not reply in time'),
    };
  } on Exception catch (error) {
    return StageReply.failed('the model failed (${error.runtimeType})');
  }
}
