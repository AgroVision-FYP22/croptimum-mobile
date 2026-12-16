# Croptimum local AI

Hide inference engines and native handles behind small interfaces. Track latency, memory and cancellation at the inference boundary. Start with three modules under `lib/src/`.

| Module | Implementation guide |
|---|---|
| `slm/` | Start with one shared on-device model behind a replaceable adapter. Assemble role-specific prompts, count tokens and bound generation. Expose structured planning as a single request. |
| `vision/` | Check image quality, apply the selected model's preprocessing and return supported classes with uncertainty. Start with a lightweight classifier and evaluate calibration on representative field photos. |
| `kv_cache/` | Decide retention, restore, recomputation and eviction within device budgets. Verify exact prefix and model/runtime compatibility before reuse. Measure actual memory after eviction as well as locally reusable cache capacity. |

Expose a read-only, best-effort estimate of a compatible warm prefix and local inference cost for [placement](../croptimum_orchestration/lib/src/placement/README.md). Ranking a local option needs no cache allocation. The KV Cache Controller owns reuse and eviction when the task actually runs.

The Android pest adapter implements `PestVision` using one ONNX Runtime CPU inference per photo. It decodes to 224 × 224, returns three uncalibrated candidates and checks the 768-dimensional feature vector against 1,530 references. It defers model loading until a photo passes size and contrast checks and closes the session after collecting both outputs.

## Provisional KV-cache evaluation

Use ordinary prefill as the baseline. Compare it with retaining compatible prefixes in memory and, where the selected runtime supports it, restoring them from storage. Use real Planner prompts and the Synthesis or Judge calls that the test workflows actually need. Measure prefill latency, peak whole-app memory, and energy on physical Android devices before choosing a cache policy.

Test with fake adapters before selecting a native runtime. Compare candidate models and quantization on task quality as well as resource use.
