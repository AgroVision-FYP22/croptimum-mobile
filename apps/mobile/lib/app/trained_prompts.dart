import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The prompt a hand-supplied adapter was trained with: `short` or `long`.
/// Needed for a Synthesizer adapter; empty means `short` for the Judge.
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
  String synthesizer = _synthesizerPrompt,
  String judge = _judgePrompt,
}) => FinalizerPrompts(
  synthesizer: !ready.contains(SlmRole.synthesizer)
      ? SlmFinalizer.synthesisInstructions
      : switch (synthesizer) {
          'short' => synthesizerTrainedShortPrompt,
          'long' => synthesizerTrainedLongPrompt,
          _ => throw StateError(
            'Set CROPTIMUM_SYNTHESIZER_PROMPT to short or long.',
          ),
        },
  judge: !ready.contains(SlmRole.judge)
      ? SlmFinalizer.judgeInstructions
      : switch (judge) {
          '' || 'short' => SlmFinalizer.judgeInstructions,
          'long' => judgeTrainedLongPrompt,
          _ => throw StateError('Set CROPTIMUM_JUDGE_PROMPT to short or long.'),
        },
);
