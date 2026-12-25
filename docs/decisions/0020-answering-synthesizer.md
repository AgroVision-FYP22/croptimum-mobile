# ADR 0020: The Synthesizer answers the question above the checked facts

Status: **Proposed**. The code is on `feat/answering-synthesizer`, off by default. It changes what the paper says about the Synthesizer and the Judge, so it needs the team's agreement. Date: 25 December 2026.

## Context

The Synthesizer rewords checked facts and never sees the farmer's question ([ADR 0007](0007-slm-finalization.md)). It cannot decide, compare or explain. The cloud can, but the app must also work fully offline. The model stays Qwen3-0.6B.

## Decision

1. The template and the evidence gate make the checked facts, as before.
2. The Synthesizer reads the question and the facts, and writes one to three sentences, or says that the facts hold no answer.
3. `answerFault` refuses numbers, amounts, products, promises, months and causes that the facts and the question do not hold.
4. The Judge decides whether the facts support the answer.
5. The answer is shown **above the unchanged facts**. If any step fails, the farmer reads the facts alone.

The model reads the facts without source lines and products. It took a source's date for a fact about the crop, and it must not name products. Answers with doses can now have a direct answer, because the dose lines are never given to the model or changed.

`--dart-define=CROPTIMUM_ANSWERING=true` turns it on. The present adapters only learned to reword, so both are then left out.

## Evidence

See [the evaluation](../../evaluation/slm/answer_eval/README.md). The bare model is **not good enough to turn on**: 2 of the 8 answers it showed on fresh questions contradicted themselves, and the Judge stopped 10 of 23 wrong answers.

## Consequences

- Both roles need new adapters, trained on questions with facts and answers. Training packs exist (`synthesizer_lora_pack_v3`, `judge_lora_pack_v4`), but nothing is trained yet.
- [ADR 0021](0021-cloud-findings-and-model-facts.md) says what the model reads when cloud workers answer or the facts are long.
- A failed Judge no longer hides checked facts, as it does in `SlmFinalizer`.
- English only. Other languages get the facts alone.
