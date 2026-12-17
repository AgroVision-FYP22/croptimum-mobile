# Croptimum mobile app

This Android Flutter app currently launches a single screen.

| Path | Responsibility |
|---|---|
| `lib/main.dart` | Start Flutter and enter the app |
| `lib/app/` | App shell, theme, navigation and future composition of concrete adapters |
| `lib/features/` | User journeys and presentation state |
| `test/` | Widget and app-layer tests. Add device integration tests as features become runnable |
| `android/` | Android runner and app-level native configuration |

## Implementation guide

Compose the mobile orchestrator, Blackboard, workers, resource monitor and bridge in `lib/app/` when they are ready. Put startup and teardown there so lifecycle events reach the runtime through explicit interfaces. Keep feature widgets focused on UI and user input.

Chat is the first place to introduce a Chat Repository. It should expose transcript and progress, route typed user actions to the appropriate turn owner, and present judged results and source details. Keep scheduling, model calls, database access and delegation behind that boundary. Use one interface for the UI to observe a mobile-owned or cloud-owned turn. See [feature organization](lib/features/README.md).

## Disease agent check

`test/disease_check/` is a developer check, not app UI. It connects the real LiteRT classifier (`TfliteLeafImageAnalyzer`), the real SQLite pack (`SqliteDiseaseKnowledge`) and both disease workers in an `AgentRegistry`, as the app will, and runs them outside the chat. `test/disease_check/wiring.dart` builds the parts and M16 reuses it. The test is tagged `disease_check` and skipped by default, so `flutter test` ignores it. With `--run-skipped`, a check whose input is missing is skipped with a message naming the input.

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

## Running the app

From the repo root run `flutter pub get`. From `apps/mobile` run `flutter run` to open the app on a configured Android device or emulator, or `flutter test` for the widget smoke test. The Android application identifier is a starter identifier and can be confirmed during release setup.

## Offline pest analysis

Prepare the Pest Agent bundle before building the Android app. The team provides the setup guide and model archive separately. The bundle preparation script verifies the model, reference bank and Android libraries. It packages the reference bank and SQLite knowledge database from the repository.

Open **Pest analysis**. Choose a local photo and tap **Analyze photo**, or enter an exact common or scientific name under **Pest name**. An optional English question ranks the selected pest's offline passages. Android 9 or later is required for this feature. The app's local bundle holds packaging copies of the versioned KB and the separately obtained model and libraries.

The app uses the 102-class INT8 ConvNeXt-Tiny model, the 1,530-entry reference bank and the SQLite FTS5 pack from the measured standalone benchmark. The photo worker withholds evidence on uncertain results. Standalone RAM numbers cover the model and retrieval in isolation. Measure the combined footprint on a phone before admitting this worker alongside a loaded language model.
