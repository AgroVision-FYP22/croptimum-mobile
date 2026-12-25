# ADR 0021: Cloud findings, whole guide text and the facts the model reads

Status: **Proposed**. The code is on `feat/answering-synthesizer`. Date: 25 December 2026.

## Context

The Synthesizer on the phone must reason over the findings of every worker, local or cloud ([ADR 0020](0020-answering-synthesizer.md)). Three things stood in the way:

- The disease agent cut each guide section at 280 characters and showed three sections at most, so about 17% of the guide was lost.
- Cloud workers answer with `findings`, which the phone could not read, store or show.
- Longer facts can be more than a 0.6B model handles.

## Decision

1. **Guide text is not cut.** Up to six sections of 1,000 characters (the longest today has 697). A draft may hold 2,600 characters and 20 claims for each task. `SlmFinalizer` delivers a text over 1,200 characters without rewording it.
2. **`TaskResult` and `TaskOutcome` may hold `findings`**, with or without a payload. Findings are shown instead of the payload. Reading a cloud reply ignores unknown fields; an unknown `importance` counts as essential and an unknown `safety` as a dose. The store writes findings only when there are some, so older stored turns still open.
3. **`selectFindings` is the one place that chooses what is shown.** The writer, rule `DOS-01` and both finalizers call it. Details go first. Three products are shown at most. Fertilizer steps are shown all or not at all. A remark on a dose appears only with its dose. A restricted pesticide is never shown. Doses wait while a linked pest or disease is not settled.
4. **`FindingsRenderer` writes them with the labels of the offline guide**, such as `Farm practices:`. An unknown kind is shown without a label. Conditions are always shown.
5. **The model reads at most 1,700 characters** (`factsForModel`). Longer facts lose whole sentences: every task gets a fair share, and sentences that share words with the question stay first. The farmer still reads all the facts.

If the cloud writes the final answer itself, the phone shows that answer and its sources, and none of this runs.

## Evidence

- All 81 sections of the 29 diseases in the offline guide reach the facts whole. The longest is 1,176 characters, so sentence picking does not run for a single disease question today.
- The real cloud results in `packages/croptimum_contracts/test/fixtures/edge_handle/` pass the evidence gate.
- An untrained model answered 21 of 38 questions right with 216 characters of facts and 14 to 17 with 1,042 to 2,792. This is why there is a limit, and why the packs now hold long facts. 1,700 is a choice, not a measured best value.

## Consequences

- **Not built:** the network client to the cloud, sign-in, and the code that turns a cloud `TaskResult` into a `TaskOutcome`. Its `outputDigest` must cover the findings.
- Longer facts take longer to read on a phone. This has not been measured.
- Until the cloud sends product names in `values`, the check that the model names no product relies on how a product line is written.
- The `findings` wording is English only.
