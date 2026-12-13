# Croptimum local AI

Hide inference engines and native handles behind small interfaces. Track latency, memory and cancellation at the inference boundary. Start with three modules under `lib/src/`.

| Module | Implementation guide |
|---|---|
| `slm/` | Host the shared model, assemble role-specific prompts, count tokens and bound generation. Expose structured planning as a single request and keep model adapters replaceable. |
| `vision/` | Check image quality, apply the selected model's preprocessing and return supported classes with uncertainty. Start with a lightweight classifier and evaluate calibration on representative field photos. |
| `kv_cache/` | Decide retention, restore, recomputation and eviction within device budgets. Verify exact prefix and model/runtime compatibility before reuse. Measure actual memory after eviction as well as locally reusable cache capacity. |

Expose a read-only, best-effort estimate of a compatible warm prefix and local inference cost for [placement](../croptimum_orchestration/lib/src/placement/README.md). Ranking a local option needs no cache allocation. The KV Cache Controller owns reuse and eviction when the task actually runs.

Test with fake adapters before selecting a native runtime. Compare candidate models, quantization and cache policies on physical devices, including whole-app memory, latency, energy and output quality.
