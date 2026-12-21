# Android host checkpoint integration check

The Android adapter supports on-demand fixed-prefix checkpoints through the ordinary `LocalSlmHost` inference path. This debug probe uses the production Planner prompt builder, catalog-derived grammar, native backend and deterministic plan validator with a small synthetic Weather catalog. It runs full prefill, creates a checkpoint, restarts the process, restores the checkpoint, corrupts its state file, verifies full-prefill fallback and creates a replacement. It compares the resulting Planner output across paths.

The probe uses a separate app-cache directory and does not modify the regular role checkpoints. Build and install it after provisioning the regular LFM2 model:

```powershell
cd apps/mobile
$env:ORG_GRADLE_PROJECT_includePestBundle='false'
flutter build apk --debug --target lib/kv_host_checkpoint_probe.dart --target-platform android-arm64
adb -s DEVICE_SERIAL install -r build/app/outputs/flutter-apk/app-debug.apk
cd ../..
python evaluation/slm/android_host_checkpoint_probe.py --serial DEVICE_SERIAL --output .dart_tool/lfm2-host-checkpoint-integration.json
```

For the emulator use android-x64. Pass --adb with the SDK adb path if it is not on PATH. The debug APK uses the main package ID. Reinstall the normal application after the test. The runner clears only its own test checkpoint files and saves the result of each completed process.

On the x86-64 emulator, the create and restart-restore paths produced the same valid Planner proposal as full prefill for the test fixture. The checkpoint reused 328 prompt tokens. Deliberately altering the state caused an incompatible result and full-prefill fallback; a subsequent request recreated the checkpoint. [Raw result](../../.dart_tool/lfm2-host-checkpoint-integration.json).

A separate normal Assistant smoke test with the AVX2 emulator build reported checkpoint creation on the first Planner call and restoration on the second, with 328 tokens reused in each. Both turns reached the language-model Planner, but the Weather HTTP requests timed out and the final answers abstained, so this does not demonstrate a successful complete Weather workflow. The single emulator run is not a performance evaluation. Its local trace is `.dart_tool/lfm-host-app-avx-smoke.json`.

These checks do not establish physical-phone performance or complete coverage of cancellation, storage failure, model replacement, concurrent processes, all Planner catalogs or all corruption patterns. They also do not evaluate adaptive in-memory retention. The native timing for prefill and time to first token begins after checkpoint preparation; include checkpoint preparation when comparing complete paths.
