import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The prompt a hand-supplied adapter was trained with: `short` or `long`.
/// Needed for such a Synthesizer adapter; empty means `short` for the Judge.
const _synthesizerPrompt = String.fromEnvironment(
  'CROPTIMUM_SYNTHESIZER_PROMPT',
);
const _judgePrompt = String.fromEnvironment('CROPTIMUM_JUDGE_PROMPT');

/// The Synthesizer and Judge prompts that fit the adapters that are [ready].
///
/// An adapter and its prompt are used together or not at all, so a role whose
/// adapter is missing keeps the prompt of the bare model. Throws [StateError]
/// for a name that is not a prompt, which is a mistake in the build.
FinalizerPrompts trainedFinalizerPrompts(
  Set<SlmRole> ready, {
  Set<SlmRole> pinned = const {},
  String synthesizer = _synthesizerPrompt,
  String judge = _judgePrompt,
}) => FinalizerPrompts(
  synthesizer: !ready.contains(SlmRole.synthesizer)
      ? SlmFinalizer.synthesisInstructions
      : switch (_setting(SlmRole.synthesizer, synthesizer, pinned)) {
          'short' => synthesizerTrainedShortPrompt,
          'long' => synthesizerTrainedLongPrompt,
          _ => throw StateError(
            'Set CROPTIMUM_SYNTHESIZER_PROMPT to short or long.',
          ),
        },
  judge: !ready.contains(SlmRole.judge)
      ? SlmFinalizer.judgeInstructions
      : switch (_setting(SlmRole.judge, judge, pinned)) {
          '' || 'short' => SlmFinalizer.judgeInstructions,
          'long' => judgeTrainedLongPrompt,
          _ => throw StateError('Set CROPTIMUM_JUDGE_PROMPT to short or long.'),
        },
);

/// Whether the model may answer the question: only with both adapters trained
/// for it. The bare model is not good enough (ADR 0020).
bool canAnswer(Set<SlmRole> ready) =>
    ready.containsAll({SlmRole.synthesizer, SlmRole.judge});

/// The prompts for answering the question that fit the adapters that are
/// [ready]. Trained instructions go without examples, as in the training.
AnsweringPrompts trainedAnsweringPrompts(Set<SlmRole> ready) {
  const bare = AnsweringPrompts();
  const trained = AnsweringPrompts.trained();
  final synthesizer = ready.contains(SlmRole.synthesizer) ? trained : bare;
  final judge = ready.contains(SlmRole.judge) ? trained : bare;
  return AnsweringPrompts(
    synthesizer: synthesizer.synthesizer,
    synthesizerExamples: synthesizer.synthesizerExamples,
    judge: judge.judge,
    judgeExamples: judge.judgeExamples,
  );
}

/// The adapters [pinned] in `local_models.dart` were trained with `short`.
String _setting(SlmRole role, String setting, Set<SlmRole> pinned) {
  if (!pinned.contains(role)) return setting;
  if (setting == '' || setting == 'short') return 'short';
  throw StateError('The pinned ${role.name} adapter needs the short prompt.');
}
