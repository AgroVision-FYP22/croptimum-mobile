# 0007: SLM synthesis and semantic judging

The Assistant uses the shared Local SLM Host for Planner, Synthesizer and semantic Judge when an inference host is supplied. Synthesis and judging have distinct user-free fixed instructions eligible for role checkpoints. Calls are sequential, bounded by the turn deadline and cancellable. Scheduling and workflow decisions remain deterministic.

The existing template finalizer first checks accepted evidence, freshness, gaps and revision requirements. A non-PASS outcome is returned directly. On PASS, its checked text is the only source for an SLM-written answer. A separate semantic Judge compares the candidate with that text and returns a constrained PASS or ABSTAIN. Only exact PASS permits delivery; an invalid response, timeout or inference failure abstains. When no inference host is supplied, the existing deterministic finalizer is used.

This gate checks the template's structured claims, not the free-form SLM text. Semantic model review is fallible and does not prove grounding, safety, accuracy, or multilingual quality. Measure those properties against independent human-reviewed references before making claims or relying on generated advice. The implementation does not yet provide resource-adaptive memory retention or physical-device evaluation.

A single LFM2 emulator smoke test with synthetic forecast text completed both calls and abstained. The draft added a statement that the forecast lacked specific details, which was absent from the source. This is a useful failure observation, not a measurement of either component's error rate. Raw local log: `.dart_tool/slm-finalization-detail.log`.
