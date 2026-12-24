# Croptimum mobile app

The Android app. A farmer asks a question in English, with or without a photo, and gets a checked answer or a question back. The app also has a separate **Pest analysis** screen and, outside release builds, an **Orchestrator simulator**.

| Path | Responsibility |
|---|---|
| `lib/main.dart` | Start Flutter and enter the app |
| `lib/app/` | Composition: builds the agents, planner, store and model host, and runs one question from message to answer |
| `lib/app/turn_inputs/` | Reads place, day, crop, area, pest name and soil test from the message, with fixed rules ([ADR 0010](../../docs/decisions/0010-message-reader.md)) |
| `lib/features/` | Screens and presentation state. See [feature organization](lib/features/README.md) |
| `test/` | Widget and app-layer tests |
| `evaluation/` | Measurement tools, not part of `flutter test` |
| `android/` | Android runner, photo picker, local language model and Pest code |

`lib/app/assistant_composition.dart` is the one place where concrete parts are joined. Widgets call only `AssistantTurnService`.

## Building and running

From the repository root run `flutter pub get`. Then, from `apps/mobile`:

```bash
flutter test
```

**Debug build without Pest.** This needs no extra files:

```bash
flutter build apk --debug --target-platform android-arm64 --android-project-arg=includePestBundle=false
```

**Build with Pest.** Get `croptimum-pest-model-int8.zip` (with `vision.onnx` at its top level) from the team. From the repository root, run the command below once, then build without `includePestBundle=false`. It downloads two Android libraries and checks every file:

```bash
python3 ml/prepare_pest_bundle.py --model-source PATH_TO_ZIP
```

- A plain `flutter run` or `flutter build` stops with a list of missing files until the bundle is prepared. A release build always needs it.
- `--android-project-arg=pestBundleDir=/absolute/path` uses a bundle prepared in another checkout.
- `--android-project-arg=localSlmLlamaSource=/absolute/path` uses a local copy of the pinned llama.cpp source.
- `--dart-define=CROPTIMUM_TRACE_TIMINGS=true` prints how long each step takes.
- An APK holds only the phone type asked for. An x86_64 emulator needs `--target-platform android-x64`.

## Files the app looks for on the phone

None of these are in git or in the APK. Each agent works, or is left out, by what is there. The folders are inside the app's documents folder.

| Files | Without them |
|---|---|
| `packs/soil/`: `soil_knowledge.sqlite`, `manifest.json`; `packs/soil_map/`: `soil_map.sqlite`, `manifest.json` | No soil agent, and no crop is read from a message |
| `packs/disease/`: `disease_pack.sqlite`, `manifest.json` | No disease agent |
| `models/disease/`: `disease_int8.tflite`, `manifest.json` (a copy of `ml/disease_classifier/manifest.json`) | A named disease is still looked up. A photo is answered with "The photo was not checked for plant diseases" |

The pack builders are described in [knowledge_packs](../../knowledge_packs/README.md). The language model and the Planner adapter are downloaded from the app. Installing the disease pack adds two lines to the Planner's prompt, so measure its accuracy before giving that pack to farmers ([ADR 0014](../../docs/decisions/0014-optional-disease-agent.md)).

## Photos

`PhotoChannel.kt` picks a photo and keeps only the last one, under a random reference. The Pest code reads the original. The disease check gets its bytes; a photo over 5 MB or 20 megapixels is first made smaller (longer side 2,048 pixels), which needs Android 9.

## Disease agent check

`test/disease_check/` is a developer check, not app UI. It connects the real LiteRT classifier (`TfliteLeafImageAnalyzer`), the real SQLite pack (`SqliteDiseaseKnowledge`) and both disease workers in an `AgentRegistry`, and runs them outside the chat. `test/disease_check/wiring.dart` builds the parts. The test is tagged `disease_check` and skipped by default, so `flutter test` ignores it. With `--run-skipped`, a check whose input is missing is skipped with a message naming the input.

Inputs are given with `--dart-define`:

| Input | Meaning |
|---|---|
| `MODEL_DIR` | Folder with the converted models, e.g. `D:\Projects\croptimum-artifacts\m07\converted`. The manifest is read from `ml/disease_classifier/manifest.json`, and the model file is checked against its hash |
| `PACK_DIR` | Folder with the built pack and its `manifest.json`. Default `../../knowledge_packs/build/disease` (relative to `apps/mobile`) |
| `PHOTO`, `CROP` | Identify: a `.jpg`, `.png` or `.webp` file, or a folder of them, and `tomato`, `potato` or `capsicum` |
| `TOPIC`, `CROP`, `ASPECT` | Lookup: a disease name or alias, the crop and, optionally, `symptoms`, `cause`, `control`, `prevention` or `all` |
| `DATASET` | Optional. The PlantVillage folder, e.g. `E:\croptimum-disease-agent\data\images\PlantVillage`. The 20 images in `ml/disease_classifier/file_lists/preprocess_check.txt` are then identified and compared with the expected class. The run prints how many are listed, found and missing, and fails if none is found |
| `PARITY_DIR` | Optional, with `DATASET`. The M08 parity references, e.g. `D:\Projects\croptimum-artifacts\m08\parity` (made as the `croptimum_local_ai` README says). The expected class is then Python's int8 answer for each image, crop-masked, so the check shows the phone pipeline matches Python. Without it the expected class is the image's folder name taken as the visual label, as `ml/disease_classifier/verify.py` does. The output says which reference was used |

On Windows the LiteRT plugin does not find its library in a pub workspace, so first point `TFLITE_LIB_PATH` at it (the `flutter_litert` version is the one in `pubspec.lock`):

```powershell
$env:TFLITE_LIB_PATH = "$env:LOCALAPPDATA\Pub\Cache\hosted\pub.dev\flutter_litert-4.3.0\windows\libtensorflowlite_c-win.dll"
```

Run both from `apps/mobile`. Identify a photo:

```powershell
flutter test test/disease_check --run-skipped --tags disease_check --dart-define=MODEL_DIR=D:\Projects\croptimum-artifacts\m07\converted --dart-define=PHOTO=D:\photos\leaf1.jpg --dart-define=CROP=tomato
```

Look up a topic:

```powershell
flutter test test/disease_check --run-skipped --tags disease_check --dart-define=MODEL_DIR=D:\Projects\croptimum-artifacts\m07\converted --dart-define=TOPIC="early blight" --dart-define=CROP=tomato --dart-define=ASPECT=symptoms
```

Check the 20 PlantVillage images against Python's answers:

```powershell
flutter test test/disease_check --run-skipped --tags disease_check --dart-define=MODEL_DIR=D:\Projects\croptimum-artifacts\m07\converted --dart-define=DATASET=E:\croptimum-disease-agent\data\images\PlantVillage --dart-define=PARITY_DIR=D:\Projects\croptimum-artifacts\m08\parity
```

Each identify or lookup run prints a summary and writes it, with the full `TaskResult` JSON, to `apps/mobile/build/disease_check/` (ignored by git). The file name holds the photo name, or the topic and the aspect (`all` when none is given). The summary shows the gate, the top three candidates with scores and display names, each guidance claim with its source and page, and the gaps. Scores are rankings from an uncalibrated public model, so every identify result is `partial` with the gap `disease.uncalibrated_scores`. Don't commit photos, models, packs or output.

## Emulator check of 24 December 2026

The merged app was run on an arm64 Android 14 emulator with 4 GB, with planner v1, the soil and disease packs, and the real Pest and Disease models. These are not phone results.

| Question | Result |
|---|---|
| Rain in Kandy tomorrow | Forecast for the right place and day |
| pH 5.2 for tomato | Range, lime table and sources |
| How to control a named pest, and what to spray | Control advice for that pest |
| A named disease (two questions) | **Wrong plan:** the app asked for a photo. Planner v1 was not trained on the disease operations |
| A colour pattern as an "insect" | Refused: no close match |
| The same pattern as a "tomato leaf" | Listed three possible diseases, with the warnings for low confidence and a poor photo |

The app used up to 1.37 GB (PSS). No real pest or leaf photo has been tried, so nothing here says how often the photo checks are right. The disease check has no test for "this is not a leaf".

## Offline pest analysis

Prepare the bundle first, as described in [Building and running](#building-and-running). It packages the model, the reference bank and the SQLite knowledge database.

Open **Pest analysis**. Choose a local photo and tap **Analyze photo**, or enter an exact common or scientific name under **Pest name**. An optional English question ranks the selected pest's offline passages. Android 9 or later is required for this feature. The app's local bundle holds packaging copies of the versioned KB and the separately obtained model and libraries.

The app uses the 102-class INT8 ConvNeXt-Tiny model, the 1,530-entry reference bank and the SQLite FTS5 pack from the measured standalone benchmark. The photo worker withholds evidence on uncertain results. In the Assistant, `pestSearchWords` turns the farmer's question into the profile section to quote, cultural control by default. The agent never quotes a passage that names a pesticide banned or severely restricted in Sri Lanka (`restricted_pesticides.dart`). Standalone RAM numbers cover the model and retrieval in isolation. Measure the combined footprint on a phone before admitting this worker alongside a loaded language model.
