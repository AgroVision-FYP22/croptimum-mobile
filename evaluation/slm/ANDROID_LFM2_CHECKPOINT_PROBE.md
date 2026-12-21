# LFM2 Planner checkpoint feasibility probe

This debug-only probe renders two requests with the production Planner prompt builder and a small synthetic operation catalog. The date input's presence and the question differ. It tokenizes both rendered messages through the Android inference backend and chooses their shared prefix, ending before the first differing token. This is a fixture for native-state feasibility; actual Assistant catalogs, grammars and questions still require separate verification.

The first app process loads LFM2-700M Q4_K_M, prefills the shared prefix, saves sequence state and the runtime's reported sequence position bounds in private cache storage, and records greedy full-prefill output token IDs for both inputs. A second process loads the checkpoint, checks embedded prefix tokens and the saved position bounds, and generates the same continuations. The runner compares the generated token IDs. It also checks rejection of a changed prefix and a truncated checkpoint, then compares the probe's explicit full-prefill fallbacks. The probe is guarded by the Android debuggable flag.

The model's state can contain more than attention KV tensors. The probe uses the native complete sequence-state file API and verifies observed behavior for this fixture. The reported save duration includes prefix prefill and file writing. Restore duration includes the native state read and verification; neither number is a phone performance result.

## Emulator feasibility result

On the x86-64 Android emulator, using LFM2-700M Q4_K_M and the pinned llama.cpp b12780 runtime, the two fixture prompts shared a 350-token prefix. The saved sequence-state file was 4,429,720 bytes (about 4.22 MiB). After an app process restart, each fixture produced the same 24 greedy token IDs as its matched full-prefill reference. A changed prefix and a truncated checkpoint were rejected, and explicit full-prefill reruns produced the reference tokens.

The runtime reported both the minimum and maximum sequence positions as 349 for the saved LFM2 state. An initial check that required the minimum position to be zero rejected the restore. The probe now records the position bounds before saving and compares them after restore. The saved and restored state behavior is specific to this runtime and model.

In this single run, prefix prefill plus writing took about 27.0 seconds, and restore plus position/token verification took about 48 ms. The emulator's file cache was uncontrolled. These observations establish a limited feasibility result, not a representative performance comparison. The test uses greedy token generation without the production Planner grammar, checks only 24 tokens per input and does not establish plan quality. [Raw probe results](../../.dart_tool/lfm2-checkpoint-probe-extended.json).

## Run

Provision the LFM2 model using the regular app first. Build the debug probe from apps/mobile. Set includePestBundle according to your environment; the example disables the bundle for local debug work.

```powershell
$env:ORG_GRADLE_PROJECT_includePestBundle='false'
flutter build apk --debug --target lib/kv_checkpoint_probe.dart --target-platform android-arm64
adb -s DEVICE_SERIAL install -r build/app/outputs/flutter-apk/app-debug.apk
```

Use android-x64 for the emulator. From the repository root run:

```powershell
python evaluation/slm/android_checkpoint_probe.py --serial DEVICE_SERIAL --output .dart_tool/lfm2-checkpoint-probe.json
```

Pass --adb with the Android SDK adb path when needed. The runner removes its own probe files from the app cache, then restarts the app for the save and restore stages. It saves raw results and fails if token outputs or rejection checks differ. The debug APK uses the main app package ID, so restore the normal APK after testing.

## Boundaries

This probe is not the production adaptive cache implementation. Its checkpoint and position sidecar are for controlled debugging, not general reuse. It has no production checkpoint manifest, checksum, model/runtime identity validation or atomic persistence. Its changed-prefix and truncated-file checks exercise controlled failures, not all corruption cases. The normal host continues full prefill. Native path selection, Resource Monitor integration, multiple role residency, realistic Planner fixtures and physical-phone measurements remain later work.
