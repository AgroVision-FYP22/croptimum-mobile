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

From the repo root run `flutter pub get`. From `apps/mobile` run `flutter run` to open the app on a configured Android device or emulator, or `flutter test` for the widget smoke test. The Android application identifier is a starter identifier and can be confirmed during release setup.

## Offline pest analysis

Prepare the Pest Agent bundle before building the Android app. The team provides the setup guide and model archive separately. The bundle preparation script verifies the model, reference bank and Android libraries. It packages the reference bank and SQLite knowledge database from the repository.

Open **Pest analysis**. Choose a local photo and tap **Analyze photo**, or enter an exact common or scientific name under **Pest name**. An optional English question ranks the selected pest's offline passages. Android 9 or later is required for this feature. The app's local bundle holds packaging copies of the versioned KB and the separately obtained model and libraries.

The app uses the 102-class INT8 ConvNeXt-Tiny model, the 1,530-entry reference bank and the SQLite FTS5 pack from the measured standalone benchmark. The photo worker withholds evidence on uncertain results. Standalone RAM numbers cover the model and retrieval in isolation. Measure the combined footprint on a phone before admitting this worker alongside a loaded language model.
