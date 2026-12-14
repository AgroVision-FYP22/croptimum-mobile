# Croptimum local AI

Hide inference engines and native handles behind small interfaces. Track latency, memory and cancellation at the inference boundary. Start with three modules under `lib/src/`.

| Module | Implementation guide |
|---|---|
| `slm/` | Start with one shared on-device model behind a replaceable adapter. Assemble role-specific prompts, count tokens and bound generation. Expose structured planning as a single request. |
| `vision/` | Check image quality, apply the selected model's preprocessing and return supported classes with uncertainty. Start with a lightweight classifier and evaluate calibration on representative field photos. |
| `kv_cache/` | Decide retention, restore, recomputation and eviction within device budgets. Verify exact prefix and model/runtime compatibility before reuse. Measure actual memory after eviction as well as locally reusable cache capacity. |

Expose a read-only, best-effort estimate of a compatible warm prefix and local inference cost for [placement](../croptimum_orchestration/lib/src/placement/README.md). Ranking a local option needs no cache allocation. The KV Cache Controller owns reuse and eviction when the task actually runs.

## Implemented and planned

**Vision runtime: implemented.** `TfliteLeafImageAnalyzer` is the `LeafImageAnalyzer` port, running a public CNN trained on PlantVillage ([manifest](../../ml/disease_classifier/manifest.json)). Scores are ranking values: the model is not calibrated, and nothing has been measured on field photos. Quality thresholds in `VisionConfig` are placeholders.

**Planned:** calibration and an own model trained on field-representative photos; `slm/`; `kv_cache/`.

The app supplies:

- an `ArtifactStore` for photo bytes;
- the manifest text (`VisionManifest.parse`) and a loader for `disease_int8.tflite` (`LiteRtInferenceEngine`);
- the crop of each visual label, from the knowledge pack;
- `const FlutterImageDecoder()`.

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

## Provisional KV-cache evaluation

Use ordinary prefill as the baseline. Compare it with retaining compatible prefixes in memory and, where the selected runtime supports it, restoring them from storage. Use real Planner prompts and the Synthesis or Judge calls that the test workflows actually need. Measure prefill latency, peak whole-app memory, and energy on physical Android devices before choosing a cache policy.

Test with fake adapters before selecting a native runtime. Compare candidate models and quantization on task quality as well as resource use.
