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
