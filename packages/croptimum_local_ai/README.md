# Croptimum local AI

Hide inference engines and native handles behind small interfaces. Track latency, memory and cancellation at the inference boundary. Start with three modules under `lib/src/`.

| Module | Implementation guide |
|---|---|
| `slm/` | Start with one shared on-device model behind a replaceable adapter. Assemble role-specific prompts, count tokens and bound generation. Expose structured planning as a single request. |
| `vision/` | Check image quality, apply the selected model's preprocessing and return supported classes with uncertainty. Start with a lightweight classifier and evaluate calibration on representative field photos. |
| `kv_cache/` | Decide retention, restore, recomputation and eviction within device budgets. Verify exact prefix and model/runtime compatibility before reuse. Measure actual memory after eviction as well as locally reusable cache capacity. |

## Implemented and planned

**Vision runtime: implemented.** `TfliteLeafImageAnalyzer` is the `LeafImageAnalyzer` port, running a public CNN trained on PlantVillage ([manifest](../../ml/disease_classifier/manifest.json)). Scores are ranking values: the model is not calibrated, and nothing has been measured on field photos. Quality thresholds in `VisionConfig` are placeholders.

**Local SLM Host and role KV policy: implemented** under `slm/` and `kv_cache/`; see the guide below.

**Planned:** calibration and an own model trained on field-representative photos.

The app supplies:

- an `ArtifactStore` for photo bytes;
- the manifest text (`VisionManifest.parse`) and a loader for `disease_int8.tflite` (`LiteRtInferenceEngine`);
- the crop of each visual label, from the knowledge pack;
- `const FlutterImageDecoder()`.

`LiteRtInferenceEngine` and `FlutterImageDecoder` need Flutter, so they come from `package:croptimum_local_ai/flutter.dart`. The main library, `croptimum_local_ai.dart`, stays plain Dart so that `croptimum_agents` and the `evaluation/slm` scripts can import it.

Android needs API 24 or later (`flutter_litert`). The engine always uses the XNNPACK delegate, because the other int8 kernels give different outputs from the ones the model was verified with.

Two differences from the Python preprocessing:

- Photos over 1024 px are first downscaled by the Flutter codec. The final tensor differs slightly from Python's single resize: under 2 levels in 255 on photo-like images, about 2.4 on a fine stripe pattern.
- Under transparent PNG or WebP pixels the codec gives black where Pillow keeps the hidden colour. Camera photos have no transparency.

## Tests

`flutter test` needs no model or dataset. Parity with Python is checked against committed synthetic images in `test/fixtures/parity`. Regenerate them after a change to `ml/disease_classifier/common.py`, its pinned Pillow version or the manifest's `input`, from this folder:

```powershell
..\..\ml\disease_classifier\.venv\Scripts\python.exe -B tool\make_parity_fixtures.py
```

The `model` tests run the real int8 model on real images. First write Python's answers to a folder outside git:

```powershell
..\..\ml\disease_classifier\.venv\Scripts\python.exe -B tool\make_parity_fixtures.py --dataset-root <PlantVillage> --artifacts-dir <converted models> --out-dir <references>
```

Then set `CROPTIMUM_DATASET_ROOT` (the same dataset), `CROPTIMUM_PARITY_DIR` (the references), `CROPTIMUM_MODEL` (`disease_int8.tflite`) and, on Windows, `TFLITE_LIB_PATH` (`windows\libtensorflowlite_c-win.dll` in the `flutter_litert` package in the pub cache), and run:

```powershell
flutter test --tags model --run-skipped
```

## Local SLM Host implementation guide

The Assistant uses **Qwen3-0.6B Q4_K_M** with a trained adapter for the Planner, the Synthesizer and the Judge on Android ([ADR 0013](../../docs/decisions/0013-qwen3-and-planner-v1.md), [ADR 0018](../../docs/decisions/0018-trained-adapters-by-default.md)). The CPU backend uses llama.cpp b12780, two threads, a 2,048-token context and greedy decoding. The debug-only research modes use 5,120 tokens instead, so that three long role prompts can stay in memory ([sizes and measurements](../../docs/kv-residency-status.md)). A grammar built from the listed operations constrains the Planner to one-line plans ([ADR 0012](../../docs/decisions/0012-whole-plan-planner.md)). The deterministic decoder and validator still check the operation catalog, bindings and graph. The template Synthesizer and Judge remain deterministic. [Model card and license](https://huggingface.co/Qwen/Qwen3-0.6B) · [4-bit file](https://huggingface.co/bartowski/Qwen_Qwen3-0.6B-GGUF) · Adapters: [Planner](https://huggingface.co/croptimum/mobile-planner-lora), [Synthesizer](https://huggingface.co/croptimum/mobile-synthesizer-lora), [Judge](https://huggingface.co/croptimum/mobile-judge-lora) · [Pinned llama.cpp source and license](https://github.com/ggml-org/llama.cpp/tree/09c1410642fa0395ca234571980093bc5c7f2ef5) · [Shared inference contract](../croptimum_contracts/lib/src/inference/slm_inference.dart)

### Install the model on Android

Open **Ask Croptimum** and tap **Download offline assistant (545 MB)**. The app downloads the pinned model and the three role adapters to app-private no-backup storage. It verifies the byte count and SHA-256 of each before replacing the temporary download with the usable file. Restart the app afterwards; questions then use the local Planner without a cloud planning request. The files are named in `apps/mobile/lib/app/local_models.dart`. Keyword planning remains available if the model is absent or local planning fails. The app uses the same Workflow Executor and validator for both paths.

Android builds fetch the pinned runtime source via CMake and verify its archive checksum. The local model uses 64-bit Android ABIs `arm64-v8a` and `x86_64`. The independent Pest build option still applies. To build a keyword-only debug APK from `apps/mobile/android`, run:

```powershell
.\gradlew.bat :app:assembleDebug -PincludeLocalSlm=false -PincludePestBundle=false
```

On arm64 the app picks the fastest CPU code the phone supports when it creates the host ([ADR 0013](../../docs/decisions/0013-qwen3-and-planner-v1.md#cpu-code-chosen-on-the-phone)). Record the `CroptimumSlm: CPU code` log line with every benchmark.

For x86-64 emulator benchmarking, `-PlocalSlmEmulatorAvx2=true` enables AVX2, FMA and F16C. Use this option only when the emulator reports support for those instructions. Record it with benchmark results.

The Assistant uses a provisional 60-second local planning deadline. One Weather smoke test with the earlier LFM2-700M model completed in about 35 seconds end to end on the x86-64 Android emulator with AVX2 and the default deadline. The app reported that it used the local plan. Phone latency and model quality still need to be measured. Override the deadline for development comparisons with `--dart-define=CROPTIMUM_PLANNER_TIMEOUT_SECONDS=90` and record the setting with each result.

For phase measurements, build in debug or profile mode with `--dart-define=CROPTIMUM_TRACE_TIMINGS=true` and filter Android logs for `CroptimumTiming`. The JSON events report microseconds for model load, prefill, generation, worker execution and the turn. They omit the question and location. Weather HTTP requests can overlap. Restart the app for an unloaded model, then repeat the same question with the Assistant still open for a resident-model measurement. Restarting the app leaves the OS file cache uncontrolled.

The Dart adapter hands off UTF-8 prompt parts to the Android worker and receives token counts and inference timings. The worker keeps model weights resident through active turns and while the Assistant is open. The Planner marks its fixed, user-free instruction prefix. The adapter derives a conservative token boundary from the rendered prompt and two divergent renderings. The Android worker creates a role checkpoint on first use, then restores it for later compatible calls. It processes the remaining tokens and clears the active sequence after each request. Adaptive in-memory retention is a separate milestone.

Checkpoints are stored in the app's private no-backup directory. The worker validates the actual model hash, runtime and installation identity, prefix-token hash, checkpoint size, state and position checksums, native embedded tokens and saved position bounds. A mismatch or read error clears the partial state and uses full prefill for that call; a later call can create a new checkpoint. Temporary files and metadata are installed in the same directory, and checksum validation protects against interrupted partial updates. The saved state of one role's fixed prompt may be at most 150 MiB, about 1,370 tokens. A longer prompt fails the call with a message that names the role and the size; it is never cached partly or silently. One model runs at a time. Only callers that explicitly supply fixed user-free instructions opt in.

The model file is hashed when loaded so that the checkpoint identity reflects the installed bytes. Checkpoint preparation time, the selected path and reused-token count are returned with inference metrics. Prefill and time-to-first-token measurements from the native generation start after checkpoint preparation, so include the checkpoint duration when calculating a complete cache-path cost.

### Role adapters

Each role can run with its own LoRA adapter on the shared model. All three are downloaded and used by default ([ADR 0018](../../docs/decisions/0018-trained-adapters-by-default.md)). The native side applies exactly the calling role's adapter, or none, before it decodes anything, and the adapter's hash and scale are part of every checkpoint and resident-state identity. The reasons and limits are in [ADR 0011](../../docs/decisions/0011-role-lora-adapters.md).

To try an adapter that is not the pinned one, supply it by hand. It must be trained for the installed model.

1. Get the hash of the adapter file with `shasum -a 256 planner_general.gguf`, or `Get-FileHash` on Windows.
2. Build a debug app with that hash:

   ```bash
   flutter build apk --debug --dart-define=CROPTIMUM_PLANNER_ADAPTER_SHA256=<hash>
   ```

   This expects an adapter that writes whole plans. For one that only names operations (ADR 0009), add `CROPTIMUM_TRAINED_PLANNER=true`. The switch must match the adapter's format. The app does not download the pinned adapter in such a build.

   For a Judge adapter, set `CROPTIMUM_JUDGE_ADAPTER_SHA256`; for a Synthesizer adapter, `CROPTIMUM_SYNTHESIZER_ADAPTER_SHA256`. They are independent. Both are for rewording, so also set `CROPTIMUM_ANSWERING=false` ([ADR 0020](../../docs/decisions/0020-answering-synthesizer.md)).

   An adapter works only with the prompt it was trained on. Add `CROPTIMUM_LONG_PLANNER_PROMPT=true` for a Planner adapter trained with the long prompt, `CROPTIMUM_JUDGE_PROMPT=long` for such a Judge, and `CROPTIMUM_SYNTHESIZER_PROMPT=short` or `long` for any Synthesizer adapter. The pinned adapters get their own prompts without a setting. The app stops at start-up if a pinned Synthesizer or Judge is combined with the long prompt, or if a Synthesizer adapter supplied by hand has no prompt named. `CROPTIMUM_FINALIZER_ADAPTERS=false` turns the pinned Synthesizer and Judge off.
3. Install the app and open the Assistant once, so that its folder exists. Then copy the file beside the model under its fixed name, `planner-adapter.gguf`, `synthesizer-adapter.gguf` or `judge-adapter.gguf`:

   ```bash
   adb push planner_general.gguf /data/local/tmp/planner-adapter.gguf
   ```

   ```bash
   adb shell run-as org.croptimum.croptimum_mobile cp /data/local/tmp/planner-adapter.gguf no_backup/
   ```

4. Restart the app. If an adapter is not used, the log says why, for example `planner adapter not used: incompatible`.

`usableRoleAdapters` in the app returns the adapters that are ready; a role is a key exactly when its adapter can be used. The Planner's trained prompt is on only when its adapter is ready.

**Checked:** see the evidence section of ADR 0011. The Planner's adapter has run on an arm64 emulator ([ADR 0013](../../docs/decisions/0013-qwen3-and-planner-v1.md#emulator-check)). The three pinned adapters have run on a Pixel 6 ([ADR 0018](../../docs/decisions/0018-trained-adapters-by-default.md#on-a-phone)). **Not checked:** memory on a phone.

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

The Android backend currently uses a fixed on-demand policy. It creates or restores an eligible role checkpoint and clears the active sequence after the request. The separate KV policy is a decision function for the later adaptive controller. It can compare qualified resident, restore, and prefill paths and rank inactive prefixes within a supplied capacity. Resource-aware multi-role retention and physical memory release are not yet connected to this policy. [KV policy and compatibility checks](../../docs/architecture/policies.md#kv-cache-controller)

**Example.** The Planner completes, then the phone waits for a cloud specialist. Memory pressure leads the controller to release an inactive KV checkpoint. When the Synthesizer runs, it uses the already-loaded weights and builds its prompt from the current findings. It can use a verified prefix if one remains, or prefill the prompt again.

## Android implementation and evaluation order

1. **Wire a fake host first.** Exercise serialization, bounded output, timeout and cancellation, and reuse of one loaded model across roles. Include a turn that continues after the chat closes and a chat that reopens during the idle grace period.
2. **Run one physical-device baseline.** Use the pinned Qwen3-0.6B Q4_K_M build. Compare a cold model load with a second call using warm weights and fresh prefill. Record load, queue, prefill and decode time, token counts, peak whole-app memory, and whether the Planner selected the right operations and arguments.
3. **Qualify native KV operations.** Compare fresh prefill, verified RAM reuse, and static-prefix restore where supported. Hold model residency, prompts, and decoding settings constant across these comparisons. Test a changed prefix, a failed restore, and cancellation followed by a clean request. Measure memory during restore and after checkpoint release, and record physical memory separately from available KV slots. Measure energy when the setup supports it.
4. **Select the runtime and cache policy from the pilot.** Keep the runtime build, model and quantization, context size, thread settings, and cache limits provisional. Compare a stronger model if the first candidate misses the task or language quality targets. Consider LiteRT-LM if the CPU baseline misses device targets, and check the cache operations required for the study before switching.

Use real Planner prompts and the Synthesis or Judge calls the test workflows actually make. Record the device, runtime build, model and prompt configuration with each result. [Android feasibility and evaluation protocol](../../docs/research/evaluation.md#first-feasibility-experiment)
Expose a read-only, best-effort estimate of a compatible warm prefix and local inference cost for [placement](../croptimum_orchestration/lib/src/placement/README.md). Ranking a local option needs no cache allocation. The KV Cache Controller owns reuse and eviction when the task actually runs.

The Android pest adapter implements `PestVision` using one ONNX Runtime CPU inference per photo. It decodes to 224 × 224, returns three uncalibrated candidates and checks the 768-dimensional feature vector against 1,530 references. It defers model loading until a photo passes size and contrast checks and closes the session after collecting both outputs.

## Provisional KV-cache evaluation

Use ordinary prefill as the baseline. Compare it with retaining compatible prefixes in memory and, where the selected runtime supports it, restoring them from storage. Use real Planner prompts and the Synthesis or Judge calls that the test workflows actually need. Measure prefill latency, peak whole-app memory, and energy on physical Android devices before choosing a cache policy.

Test with fake adapters before selecting a native runtime. Compare candidate models and quantization on task quality as well as resource use.
