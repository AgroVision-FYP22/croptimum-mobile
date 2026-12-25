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

  test('the pinned adapters get the short prompts and no others', () {
    final prompts = trainedFinalizerPrompts(both, pinned: both);
    expect(prompts.synthesizer, synthesizerTrainedShortPrompt);
    expect(prompts.judge, SlmFinalizer.judgeInstructions);
    expect(
      () => trainedFinalizerPrompts(both, pinned: both, synthesizer: 'long'),
      throwsStateError,
    );
    expect(
      () => trainedFinalizerPrompts(both, pinned: both, judge: 'long'),
      throwsStateError,
    );
  });

  test('an adapter without a known prompt stops the start', () {
    expect(() => trainedFinalizerPrompts(both), throwsStateError);
    expect(
      () => trainedFinalizerPrompts({SlmRole.judge}, judge: 'Long'),
      throwsStateError,
    );
  });

  test(
    'answering uses trained prompts only for the adapters that are ready',
    () {
      final one = trainedAnsweringPrompts({SlmRole.synthesizer});
      expect(one.synthesizer, AnsweringPrompts.trainedSynthesizer);
      expect(one.synthesizerExamples, isEmpty);
      expect(one.judge, AnsweringPrompts.judgeInstructions);
      expect(one.judgeExamples, isNotEmpty);

      final none = trainedAnsweringPrompts(const {});
      expect(none.synthesizer, AnsweringPrompts.synthesizerInstructions);
      expect(none.synthesizerExamples, isNotEmpty);

      expect(
        trainedAnsweringPrompts(both).judge,
        AnsweringPrompts.trainedJudge,
      );
    },
  );

  test('the model answers only with both adapters', () {
    expect(canAnswer(both), isTrue);
    expect(canAnswer({SlmRole.planner, SlmRole.synthesizer}), isFalse);
    expect(canAnswer({SlmRole.judge}), isFalse);
  });
}
