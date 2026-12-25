# ADR 0020: The Synthesizer answers the question above the checked facts

Status: on by default since 25 December 2026, chosen by Vihanga Munasinghe so that the app uses the trained adapters. **The Judge does not protect the farmer from wrong answers; see Evidence.** It changes what the paper says about the Synthesizer and the Judge, so it needs the team's agreement. Date: 25 December 2026.

## Context

The Synthesizer rewords checked facts and never sees the farmer's question ([ADR 0007](0007-slm-finalization.md)). It cannot decide, compare or explain. The cloud can, but the app must also work fully offline. The model stays Qwen3-0.6B.

## Decision

1. The template and the evidence gate make the checked facts, as before.
2. The Synthesizer reads the question and the facts, and writes one to three sentences, or says that the facts hold no answer.
3. `answerFault` refuses numbers, amounts, products, promises, months and causes that the facts and the question do not hold.
4. The Judge decides whether the facts support the answer.
5. The answer is shown **above the unchanged facts**. If any step fails, the farmer reads the facts alone.

The model reads the facts without source lines and products. It took a source's date for a fact about the crop, and it must not name products. Answers with doses can now have a direct answer, because the dose lines are never given to the model or changed.

Both roles use their own adapters, `synthesizer-v1.gguf` and `judge-v1.gguf` ([ADR 0018](0018-trained-adapters-by-default.md)), each with the prompt it was trained on. Without both, the model does not answer. `--dart-define=CROPTIMUM_ANSWERING=false` goes back to rewording, whose adapters are not published.

## Evidence

See [the evaluation](../../evaluation/slm/answer_eval/README.md). The bare model is **not good enough to turn on**: 2 of the 8 answers it showed on fresh questions contradicted themselves, and the Judge stopped 10 of 23 wrong answers.

The trained Synthesizer met every pass mark of its pack (`synthesizer_lora_pack_v3`, trained 25 December 2026, no change to the pack). On the 69 real-fact questions it was right in 50 of 54 that the facts answer and declined 14 of 15 that they do not. Reading them by hand found one more wrong answer than the scorer did (`t06`). On new content it stays weak at advice that joins rain and field work (0 of 4), and it says yes to "Will it rain next month?" from a one-day forecast. The app itself asks which day is meant.

The trained Judge met every pass mark of `judge_lora_pack_v4`, but those wrong answers were written by rules and by Claude. **On the trained Synthesizer's own answers it stopped 7 of 70 wrong ones** (1 of 4 on real facts) and refused 3 of 573 good ones. The labels are the pack's scorer, which is sometimes too strict, plus one correction by hand; no person has labelled them. Run on a Mac with another 4-bit build of the model, which repeated 160 of 161 of the phone file's verdicts. In a run of the whole app on a Mac, 2 of the 11 answers the phone wrote said something the facts do not, and the Judge passed both. The facts must therefore always stay below the answer.

## Consequences

- The next training data needs the Synthesizer's own mistakes for the Judge, and more varied field practices for the Synthesizer.
- [ADR 0021](0021-cloud-findings-and-model-facts.md) says what the model reads when cloud workers answer or the facts are long.
- A failed Judge no longer hides checked facts, as it does in `SlmFinalizer`.
- English only. Other languages get the facts alone.
