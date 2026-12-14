# M08. Vision runtime

**Package:** `croptimum_local_ai` (`lib/src/vision/`) · **Depends on:** M03, M07

## Goal

Implement the `LeafImageAnalyzer` port (M03) on the phone: load a photo safely, check its quality, preprocess it exactly as the M07 manifest says, run the int8 model, and return crop-masked scores. Keep everything except the plugin call testable with fakes.

## Read first

- [local AI README](../../../../packages/croptimum_local_ai/README.md)
- [components.md](../../../architecture/components.md): "Vision and language runtimes" (vision pilot paragraph)
- M03 (port), M07 (manifest format, `ml/disease_classifier/manifest.json`)
- README decisions D13, D14, D16 and conflict C14

## Step 1: runtime and decode spike (stop and ask before continuing)

Investigate and report, in a short note at the end of this file:
- **Inference plugin:** which maintained Flutter package runs LiteRT/TFLite int8 models on Android (check `tflite_flutter` and any official LiteRT Flutter package on pub.dev): maintenance status, Android support, isolate support, licence.
- **Decode route:** Flutter's codec (`dart:ui` `instantiateImageCodec` with `targetWidth`, native and fast) vs the pure-Dart `image` package. Check which applies EXIF orientation, and the time to decode a 12 MP JPEG on a phone or emulator.

Then ask the user to confirm the choices. C14 already allows `croptimum_local_ai` to depend on the Flutter SDK for the plugin.

## Files

Under `packages/croptimum_local_ai/lib/src/vision/`:

| File | Contents | Flutter-free? |
|---|---|---|
| `vision_manifest.dart` | Parses and validates the M07 manifest; checks label list length matches the model output size | yes |
| `image_limits.dart` | Limits: ≤ 5 MiB, ≤ 20 MP, min side 64 px, MIME in {jpeg, png, webp} | yes |
| `image_source.dart` | `abstract interface class ArtifactStore { Future<Uint8List> read(ArtifactRef ref); }` (the app supplies it) | yes |
| `image_header.dart` | Reads width/height from JPEG/PNG/WebP headers without full decode | yes |
| `decoded_image.dart`, `image_decoder.dart` | `DecodedImage` (RGB bytes, width, height) and `ImageDecoder` interface | yes |
| `flutter_image_decoder.dart` (or `image_package_decoder.dart`) | Chosen decode route from step 1 | per choice |
| `quality_checker.dart` | Blur (variance of Laplacian on a 256 px greyscale thumbnail) and exposure (mean luminance) with thresholds from config | yes |
| `preprocessor.dart` | Resize and normalise per manifest; produce int8 or float32 input tensors | yes |
| `inference_engine.dart` | `abstract interface class InferenceEngine { Future<List<double>> run(TypedData input); Future<void> close(); }` | yes |
| `litert_inference_engine.dart` | Plugin-backed engine, model loaded once and reused | no |
| `postprocess.dart` | Dequantise, softmax if the model outputs logits, map index → label → visual label, mask to crop, renormalise, sort | yes |
| `vision_config.dart` | Quality thresholds (placeholders, `calibrated: false`) | yes |
| `tflite_leaf_image_analyzer.dart` | `LeafImageAnalyzer` implementation wiring the parts | yes (engine injected) |

## Behaviour

**`coverage()`**: from the manifest: `modelId`, `modelVersion`, and per crop the visual labels the model covers (labels whose ontology mapping belongs to that crop). The app supplies the crop of each visual label from the knowledge pack (pass a `Map<String, Crop>` into the constructor), so this package doesn't import `croptimum_knowledge`.

**`assess(photo)`**
1. MIME not allowed → rejected `unsupported_type`. `photo.bytes` > 5 MiB → rejected `too_large` (before reading).
2. Read bytes through `ArtifactStore`; verify SHA-256 matches `photo.sha256`, else rejected `corrupt`.
3. Header dimensions: > 20 MP → `too_large`; shorter side < 64 → `too_small`; unreadable → `corrupt`. All before full decode.
4. Decode to a bounded size (longest side ≤ 1024), applying orientation. Failure → `corrupt`.
5. Blur and exposure on a 256 px greyscale thumbnail. Below reject thresholds → rejected; between reject and degraded → degraded.
6. Never throws for bad images; throws `PortException` only for internal failures (e.g. `ArtifactStore` unavailable).

**`classify(photo, crop)`**: crop not covered → `PortException(invalid_argument)`. Otherwise decode as in `assess` (cache the decoded image for the same `sha256` between `assess` and `classify`, one entry), preprocess, run the engine, postprocess. Heavy steps run off the calling isolate. Respect `timeout`: exceeded → `PortException(timeout)`.

**Resources**: load the model once on first use; `close()` releases it. Release pixel buffers after preprocessing. Only one inference at a time (queue the rest).

## Tests (`flutter test` for this package; Flutter-free parts can also run with `dart test`)

Generate synthetic images in tests (solid colours, checkerboards, noise, gradients) with the `image` package as a dev dependency. Don't commit real photos.

- Manifest: valid; label count mismatch; missing fields; hash mismatch.
- Limits: oversize by bytes; oversize by pixels (from header, without decode); too small; wrong MIME; corrupt bytes; SHA mismatch.
- Quality: sharp checkerboard ok; heavily blurred image rejected; mid blur degraded; black image too dark; white image too bright.
- Preprocessor: known 2×2 and 4×4 inputs produce the expected tensors for float and int8 (hand-computed with the manifest's scale and zero point).
- Postprocess: dequantisation; softmax on logits; crop masking and renormalisation (scores sum to 1 ± 1e-6); sorted output; unmapped labels ignored.
- Analyzer with a fake engine: end-to-end `assess` + `classify`; timeout; engine throws → `PortException(unavailable)`.
- One `@Tags(['model'])` test that runs the real int8 model on desktop if the plugin supports it, skipped by default.

## Acceptance criteria

- `LeafImageAnalyzer` implemented; no imports of other project packages besides `croptimum_contracts`; no widget imports.
- README: vision runtime implemented with a public PlantVillage model (D13); calibration and own model planned.

## Reviewer notes

- Size and pixel checks happen before full decode.
- Preprocessing matches the manifest exactly; `preprocessingHash` from the manifest is exposed for logs.
- Quality thresholds are placeholders and labelled as such.

## Commits

- `feat(local_ai): add image limits, decoding and quality checks`
- `feat(local_ai): run the disease classifier with crop masking`

## Notes from implementation (14 December 2026)

### Step 1: runtime and decode spike

Run with a throwaway app outside git, under `flutter test` on Windows and on a Pixel 7 emulator (Android 14, x86_64). No physical phone was measured. References came from `common.py` and `ai-edge-litert` 2.4.1 in Python.

**Inference plugin: `flutter_litert` 4.3.0** (publisher google.dev, Apache-2.0, Android API 24+, `IsolateInterpreter` for off-isolate runs). Its `CompiledModel` API is float32 only, so the int8 model uses `Interpreter`. `tflite_flutter` 0.12.1 was not chosen: its README calls the helper library deprecated.

- **The XNNPACK delegate is required.** With it, int8 outputs equalled Python's on all 34 tensors. Without it, none did: values differed by up to 11 output steps (about 3.8 logits). Top-1 matched either way on these images.
- Inference on the emulator: 17 to 23 ms with XNNPACK, 48 ms without.
- On Windows, `flutter test` needs `TFLITE_LIB_PATH` set to the plugin's `windows/libtensorflowlite_c-win.dll`: in a pub workspace the plugin's own lookup finds nothing.
- The Android debug build failed with a Kotlin "could not close incremental caches" error until `kotlin.incremental=false` was set. The cause was not investigated; M16 may meet it.

**Decode route: Flutter's codec (`dart:ui`).**

| | `dart:ui` codec | `image` 4.13.1 |
|---|---|---|
| JPEG pixels against Pillow | identical | differ (mean 1.05 levels, max 40) |
| Final tensor identical, 20 check images | 20 | 0 |
| EXIF orientations 1 to 8 | applied | applied with `bakeOrientation` |
| Full decode of a 4000×3000 JPEG, emulator | see below | 0.9 s |

The codec decodes that 12 MP photo bounded to 1024 px in 0.31 s on the emulator (0.07 s on desktop), plus 0.03 s to resize to 224. Full-size codec decodes on the emulator took 5.6 to 12.6 s, which includes reading the pixels back and may not hold on a phone.

**Large photos**, final tensor against Python's single resize of the full photo (mean absolute difference in levels out of 255; top-1 was unchanged in every case):

| Image | Codec bounded to 1024 | Full decode, own resize to 1024 |
|---|---|---|
| Upscaled leaves with grain, 1600 to 5000 px wide | 0.22 to 0.56 | 0.18 to 0.33 |
| Fine stripes and rings, 1600×1200 | 0.76 | 0.77 |
| Fine stripes and rings, 4000×3000 | **2.28** | 0.60 |

**Confirmed by the plan owner:** `flutter_litert`, and the codec's bounded decode. The tolerance of 2 levels applies to photo-like images; the stripe pattern is tested at 3.

### Change to behaviour step 4

The decode stays bounded at 1024 px, and Python's reference is one antialiased resize of the full photo.

- **Longest side ≤ 1024:** there is one resize, and the input tensor is identical to Python's (PNG, JPEG, WebP, grey, opaque alpha and EXIF-rotated).
- **Longer:** the codec downsamples first. The tensor must stay within a mean difference of 2 levels out of 255 (3 for a fine stripe pattern), with the same top-1.
- **Pass order:** `bilinear_resize.dart` ports Pillow 13, which runs the vertical pass first when the height shrinks by more than twice the width. With the other order, portrait photos differ by one level in many pixels. A different Pillow version in `ml/disease_classifier/requirements.txt` means regenerating the fixtures.

### Results

| Check | Windows | Emulator (x86_64) |
|---|---|---|
| Committed synthetic images up to 1024 px, identical tensors | 13 of 13 | 13 of 13 |
| Large synthetic images (JPEG, PNG, WebP), mean difference | 0.09 to 0.32 | 0.09 to 0.32 |
| 12 MP stripe pattern, mean difference | 2.35 | 2.35 |
| 20 check images: identical tensors and int8 outputs | 20 | 20 |
| 20 enlarged check images: worst difference, same top-1 | 1.10, 20 | 1.09, 20 |
| 600 holdout images: int8 outputs identical to Python | 600 | 600 |

The 600 holdout images match their folder labels 590 times after crop masking (98.33%), as Python does. All 20 check images pass the quality thresholds. On the emulator, `assess` and `classify` took 0.13 s and 0.06 s for a 256×256 photo, and 0.40 s and 0.14 s for a 4000×3000 one.

Not measured: an arm64 phone (int8 kernels can differ by architecture), and field photos.

### Choices the spec left open

- **Files:** `bilinear_resize.dart` is extra; the decoder is `flutter_image_decoder.dart`.
- **Wrong type:** `ArtifactRef` already refuses other media types, so bytes that are not the declared type are `corrupt`.
- **Exposure and blur:** a photo rejected as too dark or too bright is not also reported `blurred`.
- **Thresholds (placeholders):** Laplacian variance under 20 rejects and under 60 degrades; mean luminance under 30 or over 230 rejects, and under 50 or over 210 degrades.
- **Queue:** `assess` and `classify` share it. A call that times out keeps its place until its work ends, and one that expires while waiting never starts.
- **Timeouts:** a `Deadline` on an injectable `Clock` is checked between steps. An injectable timer answers a caller whose step never returns.
- **Failures:** every failure leaving the analyzer is a `PortException`. Anything unexpected, an `Error` included, is `unavailable`; an input tensor of the wrong size is `corrupt`.
- **`classify` on a bad photo:** throws `corrupt` for unreadable bytes and `invalid_argument` for one over the limits. It does not repeat the quality checks.
- **Manifest:** `source` and `labelMapSource` are only checked to be objects.
- **Label count:** the parser cannot know the model's output size, so the number of `labels` is checked against the output tensor when the model loads (`LiteRtInferenceEngine`) and against the values of each run (`TfliteLeafImageAnalyzer`). A mismatch is `corrupt`.
- **Preprocessing hash:** `canonical_json.dart` writes numbers as Python's `json.dumps` does (`1e-05`, `1e+16`, `1.0`); it matched Python on 60,090 floats. Whole numbers beyond 64 bits would not match.
- **Transparency:** under transparent PNG or WebP pixels the codec gives black, where Pillow keeps the hidden colour.
- **`float32`:** the preprocessing and engine handle it, but the float model was not run; the manifest describes the int8 one.
- **Engine `close`:** waits for the running inference, because the plugin's isolate would be killed while native code still used the model.

### For M09

- **`classify` does not refuse a photo that `assess` rejected.** M09 must call `assess` first and stop when the quality is `rejected`.
- Then call `classify` with the same `ArtifactRef`, to decode once.

### For M16

- The app needs Android API 24 or later, `disease_int8.tflite` supplied through `loadModel`, and the manifest text.
- If the Android build fails closing Kotlin incremental caches, set `kotlin.incremental=false` in `android/gradle.properties`.
