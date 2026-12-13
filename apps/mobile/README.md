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
