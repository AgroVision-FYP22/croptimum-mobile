# Croptimum local AI

Hide inference engines and native handles behind small interfaces. Track latency, memory and cancellation at the inference boundary. Start with three modules under `lib/src/`.

| Module | Implementation guide |
|---|---|
| `slm/` | Start with one shared on-device model behind a replaceable adapter. Assemble role-specific prompts, count tokens and bound generation. Expose structured planning as a single request. |
| `vision/` | Check image quality, apply the selected model's preprocessing and return supported classes with uncertainty. Start with a lightweight classifier and evaluate calibration on representative field photos. |
| `kv_cache/` | Decide retention, restore, recomputation and eviction within device budgets. Verify exact prefix and model/runtime compatibility before reuse. Measure actual memory after eviction as well as locally reusable cache capacity. |

## Local SLM Host implementation guide

The Dart host, runtime adapter interface, and deterministic KV policy are available. The scripted adapter exercises the same inference entry point in tests and the benchmark smoke run. A native backend can be selected and bound after the model and runtime probes. [Shared inference contract](../croptimum_contracts/lib/src/inference/slm_inference.dart)

### Shared model and chat lifecycle

Create one host in the Android app's composition root. The Planner, Synthesizer, and optional semantic Judge share one instance of the model weights. Load the model on the first admitted request that needs local inference. Keep the weights resident for the rest of that turn, including time between local calls and waits for remote specialists. Keep them resident across turns while the chat page is open.

The app tells the host whether the chat is open, and the Workflow Executor tells it when a turn starts and ends. Begin an idle grace period only when the chat is closed and no turn is active. Reopening the chat or starting a turn cancels it. Recheck both conditions before releasing the weights when the grace period expires. Choose the duration during the Android pilot.

The host accepts a replaceable residency policy. Its current chat-based implementation uses a provisional 30-second grace period. Callers can supply a different policy without changing the adapter or the inference interface.

While the model is resident, handle pressure through the KV lifecycle and admission of new work. The KV controller can release inactive state at safe boundaries. If the next operation exceeds the available budget, the host reports it to the executor for the existing fallback or limitation handling. The cache policy leaves the loaded weights in place.

### Request boundary and execution

Give callers one fakeable Dart inference interface backed by a replaceable native adapter. Each request supplies the role, scoped prompt inputs, an output token limit, and cancellation or deadline information. Where a role needs structured output, pass the applicable format constraint through the same interface. Return completed output, token counts, phase timings, or a typed failure. Keep Planner graph validation in the orchestration layer.

Run one local generation at a time on a background worker. The worker owns the native model, context, and KV handles. Start each request with its own rendered prompt, using current findings and the selected role's instructions. Check the token budget against the context limit before prefill and report overflow explicitly. Return the Planner's completed proposal in one response to keep bridge traffic small.

Keep cancellation responsive during prefill and decode. Once cancelled, stop at a safe boundary, clear the interrupted sequence, and finish cleanup before starting another request. Keep the shared weights loaded. Keep the structured reply and performance measurements independent of native handles so callers can test against a fake host.

### Resource and cache boundaries

The Resource Monitor supplies the latest observations. The Workflow Executor accounts for memory reservations and admits expensive work. The KV Cache Controller chooses the cache action, and the host applies it on the worker that owns native state. Expose a read-only, best-effort estimate of prefix warmth and local inference cost for placement. Ranking an option requires no model load, cache allocation, or restore. [Device Runtime](../croptimum_device_runtime/README.md) · [Placement](../croptimum_orchestration/lib/src/placement/README.md)

The implemented KV policy is a decision function. At actual dispatch, it compares qualified resident reuse, restore, and prefill using exact token prefix, configuration identity, and current capacity. After dispatch, the host can use the retention decision to keep already-used fixed prefixes according to likely reuse and avoided latency per byte. Pass the residual byte and slot allowance after reserving active work. Under pressure, disable inactive retention. Native checkpoint I/O and releasing native memory belong to the selected adapter. [KV policy and compatibility checks](../../docs/architecture/policies.md#kv-cache-controller)

**Example.** The Planner completes, then the phone waits for a cloud specialist. Memory pressure leads the controller to release an inactive KV checkpoint. When the Synthesizer runs, it uses the already-loaded weights and builds its prompt from the current findings. It can use a verified prefix if one remains, or prefill the prompt again.

## Android implementation and evaluation order

1. **Wire a fake host first.** Exercise serialization, bounded output, timeout and cancellation, and reuse of one loaded model across roles. Include a turn that continues after the chat closes and a chat that reopens during the idle grace period.
2. **Run one physical-device baseline.** Probe a pinned CPU build of `llama.cpp` behind a thin C interface via Dart FFI. Start with the proposed four-bit Qwen3-0.6B GGUF model. Compare a cold model load with a second call using warm weights and fresh prefill. Record load, queue, prefill and decode time, token counts, peak whole-app memory, and whether the Planner selected the right operations and arguments.
3. **Qualify native KV operations.** Compare fresh prefill, verified RAM reuse, and static-prefix restore where supported. Hold model residency, prompts, and decoding settings constant across these comparisons. Test a changed prefix, a failed restore, and cancellation followed by a clean request. Measure memory during restore and after checkpoint release, and record physical memory separately from available KV slots. Measure energy when the setup supports it.
4. **Select the runtime and cache policy from the pilot.** Keep the runtime build, model and quantization, context size, thread settings, and cache limits provisional. Compare a stronger model if the first candidate misses the task or language quality targets. Consider LiteRT-LM if the CPU baseline misses device targets, and check the cache operations required for the study before switching.

Use real Planner prompts and the Synthesis or Judge calls the test workflows actually make. Record the device, runtime build, model and prompt configuration with each result. [Android feasibility and evaluation protocol](../../docs/research/evaluation.md#first-feasibility-experiment)
Expose a read-only, best-effort estimate of a compatible warm prefix and local inference cost for [placement](../croptimum_orchestration/lib/src/placement/README.md). Ranking a local option needs no cache allocation. The KV Cache Controller owns reuse and eviction when the task actually runs.

The Android pest adapter implements `PestVision` using one ONNX Runtime CPU inference per photo. It decodes to 224 × 224, returns three uncalibrated candidates and checks the 768-dimensional feature vector against 1,530 references. It defers model loading until a photo passes size and contrast checks and closes the session after collecting both outputs.

## Provisional KV-cache evaluation

Use ordinary prefill as the baseline. Compare it with retaining compatible prefixes in memory and, where the selected runtime supports it, restoring them from storage. Use real Planner prompts and the Synthesis or Judge calls that the test workflows actually need. Measure prefill latency, peak whole-app memory, and energy on physical Android devices before choosing a cache policy.

Test with fake adapters before selecting a native runtime. Compare candidate models and quantization on task quality as well as resource use.
