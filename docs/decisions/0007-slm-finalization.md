# 0007: SLM synthesis and semantic judging

The Assistant uses the shared Local SLM Host for Planner, Synthesizer and semantic Judge when an inference host is supplied. Synthesis and judging have distinct user-free fixed instructions eligible for role checkpoints. Calls are sequential, bounded by the turn deadline and cancellable. Scheduling and workflow decisions remain deterministic.

The existing template finalizer first checks accepted evidence, freshness, gaps and revision requirements. A non-PASS outcome is returned directly. On PASS, its checked text is the only source for an SLM-written answer. A separate semantic Judge compares the candidate with that text and returns a constrained PASS or ABSTAIN. Only exact PASS permits delivery of the model's wording; an invalid response, timeout or inference failure abstains. When no inference host is supplied, the existing deterministic finalizer is used.

This gate checks the template's structured claims, not the free-form SLM text. Semantic model review is fallible and does not prove grounding, safety, accuracy, or multilingual quality. Measure those properties against independent human-reviewed references before making claims or relying on generated advice. The implementation does not yet provide resource-adaptive memory retention or physical-device evaluation.

A single LFM2 emulator smoke test with synthetic forecast text completed both calls and abstained. The draft added a statement that the forecast lacked specific details, which was absent from the source. This is a useful failure observation, not a measurement of either component's error rate. Raw local log: `.dart_tool/slm-finalization-detail.log`.

## Amendment, 22 December 2026: lost results

Live runs with Qwen3-0.6B showed the Synthesizer dropping whole results, such as every fertilizer amount in a weather and fertilizer question, while the semantic Judge answered PASS. Code now compares the two texts before the Judge runs. The wording is refused when its numbers differ from the checked text, or when any checked sentence shares fewer than half its words with it. The turn then delivers the checked text itself, which has already passed the evidence gate, and skips the Judge call. The model's wording is delivered only when it passes both this comparison and the Judge.

The comparison is strict on purpose: a wrong alarm costs only the smoother wording. It does not notice swapped numbers or a reversed meaning. Synthesis failures and a Judge ABSTAIN still abstain, as before.

The size limit of a checked answer (12 claims, 1,200 characters) now applies per task in the plan. It was one limit for the whole answer, so a correct answer to a photo and soil question was refused.
