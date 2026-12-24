import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/trained_prompts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const both = {SlmRole.synthesizer, SlmRole.judge};

  test('without adapters the prompts stay as they are, whatever is set', () {
    final prompts = trainedFinalizerPrompts(
      const {},
      synthesizer: 'long',
      judge: 'long',
    );
    expect(prompts.synthesizer, SlmFinalizer.synthesisInstructions);
    expect(prompts.judge, SlmFinalizer.judgeInstructions);
  });

  test('each ready adapter gets the prompt it was trained with', () {
    final long = trainedFinalizerPrompts(
      both,
      synthesizer: 'long',
      judge: 'long',
    );
    expect(long.synthesizer, synthesizerTrainedLongPrompt);
    expect(long.judge, judgeTrainedLongPrompt);
    final short = trainedFinalizerPrompts(both, synthesizer: 'short');
    expect(short.synthesizer, synthesizerTrainedShortPrompt);
    expect(short.judge, SlmFinalizer.judgeInstructions);
  });

  test('an adapter without a known prompt stops the start', () {
    expect(() => trainedFinalizerPrompts(both), throwsStateError);
    expect(
      () => trainedFinalizerPrompts({SlmRole.judge}, judge: 'Long'),
      throwsStateError,
    );
  });
}
