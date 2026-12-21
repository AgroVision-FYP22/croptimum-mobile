# Evaluation

Keep shareable scenarios and fixtures under `scenarios/`, benchmark tools with their instructions, and reviewed results under `reports/` as those artifacts are added. Prefer synthetic or appropriately licensed material for test inputs.

Test plan correctness and output tokens, offline task quality, placement during connectivity changes, selective recomputation and KV-cache behavior on physical phones. For the primary cache study, compare adaptive loading and retention with fixed on-demand restore, all-resident checkpoints where feasible, and full prefill under the same model residency rule. Measure whole-app memory, latency, and energy alongside task correctness. Record the methods actually used. [Cache evaluation protocol](../docs/research/evaluation.md#primary-cache-comparison)

Use the [placement evaluation guide](../docs/research/edge-cloud-placement.md) for fixed, greedy and learned comparisons, held-out replay, and physical Android verification of the lookahead policy.

The [SLM benchmark](slm/README.md) runs labeled Planner cases through the same inference interface used by the app and reports task selection, arguments, dependencies, and available resource measurements.

The [campaign setup](campaign/README.md) holds the reproducible runner, run specification, protocol, readiness matrix and analysis tool for the physical-device study.
