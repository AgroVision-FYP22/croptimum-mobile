# Evaluation

Keep shareable scenarios and fixtures under `scenarios/`, benchmark tools with their instructions, and reviewed results under `reports/` as those artifacts are added. Prefer synthetic or appropriately licensed material for test inputs.

Test plan correctness and output tokens, offline task quality, placement during connectivity changes, selective recomputation and KV-cache behavior on physical phones. Measure whole-app memory, latency and energy alongside task correctness. Use [the earlier evaluation proposal](../docs/research/evaluation.md) as a source of candidate experiment designs and record the methods actually used.

Use the [placement evaluation guide](../docs/research/edge-cloud-placement.md) for fixed, greedy and learned comparisons, held-out replay, and physical Android verification of the lookahead policy.
