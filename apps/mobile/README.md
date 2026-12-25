# Croptimum mobile app

The Android app. A farmer asks a question in English, with or without a photo, and gets a checked answer or a question back. It uses the weather and disease agents only ([ADR 0016](../../docs/decisions/0016-weather-and-disease-only.md)). Outside release builds it also has an **Orchestrator simulator**.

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

**Build.** This needs no extra files:

```bash
flutter build apk --debug --target-platform android-arm64
```

- `--android-project-arg=localSlmLlamaSource=/absolute/path` uses a local copy of the pinned llama.cpp source.
- `--dart-define=CROPTIMUM_TRACE_TIMINGS=true` prints how long each step takes.
- An APK holds only the phone type asked for. An x86_64 emulator needs `--target-platform android-x64`, and `--android-project-arg=localSlmEmulatorAvx2=true` if its CPU supports AVX2.
- The Pest agent is left out. `includePestBundle=true` packages its files again, but the app does not use them.

## Accounts (optional)

`--dart-define=CROPTIMUM_BACKEND_URL=https://...` adds an account button to the home screen: sign in, create a farmer account, give consent, sign out. Without it, the default, there is no button, no token storage is touched and no account request is made. An address that is not https (or http to this device or the emulator's host) counts as not set. Without it, questions are answered on the phone.

The signed-in account view has three switches, all off: use the cloud when online, share my approximate location, and share photos I pick. With the first on, the weather and disease tasks of a question run in the cloud when it is reachable and the farmer shares what they need; anything else, and any task the cloud fails, runs on the phone. The phone still plans and runs the turn. Each task row says `Phone` or `Cloud`.

With the switch on, the question and what was found are also sent so that the cloud writes and judges the answer, which is shown with its sources and without the phone's own facts. The phone writes it instead when the cloud fails or is too slow, when a task used a location that is not shared, or when the phone found official spray products. The answer says `Answer written by: Cloud` or `Phone` ([ADR 0023](../../docs/decisions/0023-cloud-written-answers.md)). Signing out turns the switches off. Nothing here has been run against the real server ([ADR 0022](../../docs/decisions/0022-cloud-tasks.md)).

`test/live_backend_test.dart` asks one question of a real backend. It is skipped unless `CROPTIMUM_LIVE_BACKEND` holds the address; the account comes from `CROPTIMUM_LIVE_EMAIL` and `CROPTIMUM_LIVE_PASSWORD`.

## Placing steps by cost (development)

Build with `--dart-define=CROPTIMUM_PLACEMENT=cost` and `CROPTIMUM_BACKEND_URL` to choose the site of each step of a hybrid turn by its expected cost, in place of "cloud whenever it can" ([ADR 0027](../../docs/decisions/0027-place-by-cost.md)). It has no effect in a release build, without a backend, or with the cloud switch off. The phone's model is used only with enough free memory, a known battery above 10% or charging, and no severe heat.

`AssistantAnswer.placement` records what was chosen and what ran, without the question; add `CROPTIMUM_TRACE_TIMINGS=true` to print it. `assets/placement/` holds copies of the two settings files of `croptimum_orchestration`, and a test keeps them equal. The server has no `/edge/plans` route yet, so the phone plans. It is not tuned and has not been run on a phone or against the real server.

## Testing the Synthesizer and the Judge apart (development)

Two selectors on the assistant screen choose where each one runs, so the cloud can judge a phone answer and the phone a cloud answer ([ADR 0024](../../docs/decisions/0024-choose-synthesizer-and-judge-site.md)).

1. **App:** build with `--dart-define=CROPTIMUM_ANSWER_SITES=true`, and `CROPTIMUM_BACKEND_URL` for the cloud. It has no effect in a release build.
2. **Server:** start the engine with `EDGE_SPLIT_FINALIZATION_ENABLED=true` (branch `feat/edge-split-finalization` of `product-agrovision`). Never set it on a server farmers use.
3. **Phone:** sign in, turn on the cloud switch and location sharing, and install the model with its adapters.
4. Choose a site for each part and ask. **Auto**, the default, is the app as it always is.

A card under the answer shows who wrote, who judged, the draft, the verdict and its reason. A refused draft is only on that card and is marked as not approved; the answer is then the checked facts alone. If a chosen site cannot run, the card says `UNAVAILABLE` and why. The other site never takes over.

## Files the app looks for on the phone

None of these are in git or in the APK. Each agent works, or is left out, by what is there. The folders are inside the app's documents folder.

| Files | Without them |
|---|---|
| `packs/disease/`: `disease_pack.sqlite`, `manifest.json` | No disease agent |
| `models/disease/`: `disease_int8.tflite`, `manifest.json` (a copy of `ml/disease_classifier/manifest.json`) | A named disease is still looked up. A photo is answered with "The photo was not checked for plant diseases" |

The pack builders are described in [knowledge_packs](../../knowledge_packs/README.md). The language model is downloaded from the app. The three role adapters are downloaded with it, in one tap, 545 MB together ([ADR 0018](../../docs/decisions/0018-trained-adapters-by-default.md)).

## Photos

`PhotoChannel.kt` picks a photo and keeps only the last one, under a random reference. The disease check gets its bytes; a photo over 5 MB or 20 megapixels is first made smaller (longer side 2,048 pixels), which needs Android 9.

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

These results are from before pest and soil were taken out.

## Query trial

`lib/query_trial.dart` answers recorded queries with the app's own assistant, on recorded weather and at the recorded time, and saves what each step did. It leaves out only the picker and the screens. `evaluation/query_trial.py` prepares its input from the cloud baseline. Build it with `-t lib/query_trial.dart`.
