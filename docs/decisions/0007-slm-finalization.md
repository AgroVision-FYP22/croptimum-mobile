# 0007: SLM synthesis and semantic judging

The Assistant uses the shared Local SLM Host for Planner, Synthesizer and semantic Judge when an inference host is supplied. Synthesis and judging have distinct user-free fixed instructions eligible for role checkpoints. Calls are sequential, bounded by the turn deadline and cancellable. Scheduling and workflow decisions remain deterministic.

The existing template finalizer first checks accepted evidence, freshness, gaps and revision requirements. A non-PASS outcome is returned directly. On PASS, its checked text is the only source for an SLM-written answer. A separate semantic Judge compares the candidate with that text and returns a constrained PASS or ABSTAIN. Only exact PASS permits delivery of the model's wording; an invalid response, timeout or inference failure abstains. When no inference host is supplied, the existing deterministic finalizer is used.

This gate checks the template's structured claims, not the free-form SLM text. Semantic model review is fallible and does not prove grounding, safety, accuracy, or multilingual quality. Measure those properties against independent human-reviewed references before making claims or relying on generated advice. The implementation does not yet provide resource-adaptive memory retention or physical-device evaluation.

A single LFM2 emulator smoke test with synthetic forecast text completed both calls and abstained. The draft added a statement that the forecast lacked specific details, which was absent from the source. This is a useful failure observation, not a measurement of either component's error rate. Raw local log: `.dart_tool/slm-finalization-detail.log`.

## Amendment, 22 December 2026: lost results

Live runs with Qwen3-0.6B showed the Synthesizer dropping whole results, such as every fertilizer amount in a weather and fertilizer question, while the semantic Judge answered PASS. Code now compares the two texts before the Judge runs. The wording is refused when its numbers differ from the checked text, or when any checked sentence shares fewer than half its words with it. The turn then delivers the checked text itself, which has already passed the evidence gate, and skips the Judge call. The model's wording is delivered only when it passes both this comparison and the Judge.

The comparison is strict on purpose: a wrong alarm costs only the smoother wording. It does not notice swapped numbers or a reversed meaning. Synthesis failures and a Judge ABSTAIN still abstain, as before.

The size limit of a checked answer (12 claims, 1,200 characters) now applies per task in the plan. It was one limit for the whole answer, so a correct answer to a photo and soil question was refused.

## Amendment, 23 December 2026: measured wording

[The Synthesizer evaluation](../../evaluation/slm/synthesizer_eval/README.md) scores 50 checked texts, half of them unseen while prompts were tuned. It showed that the comparison above still let some damaged wording through: a dropped source or place warning, a leaked JSON wrapper, an invented end for a sentence cut off with `…`, and "too acidic" turned into "ideal for bean growth". The comparison is now stricter. The checked text is delivered when the wording also

- drops a warning whose own words are gone, even if a similar warning remains;
- does not repeat every source line and every list of amounts word for word, in order;
- ends a cut-off sentence, denies more or less often, or changes a word of direction such as `below`;
- uses a word of substance that the checked text does not hold (English only).

Nothing that was refused before is accepted now. It still cannot notice two single numbers that swap places, or a level such as `low` given to another value.

The answer limit rose from 256 to 512 tokens, because the longest checked answers need about 400.

The prompt is unchanged. Under the stricter check its wording was kept in none of the 25 unseen examples. The best of nine other prompts was kept in 12, but really reworded only 3; the others were copies. It needs long worked examples, which leave little room in the phone's 2,048-token context, so it is not used in the app. The farmer therefore reads the checked text in almost every turn, and **no claim should be made that the model writes the answers**.

A LoRA adapter for the Synthesizer has been prepared but not trained. Using one also needs a change to [ADR 0011](0011-role-lora-adapters.md), which allows adapters for the Planner and Judge only. Printing the facts by code under a short opening written by the model was measured too. The bare model's openings contained wrong statements, and the design would change the method described for the system, so it was not adopted.
