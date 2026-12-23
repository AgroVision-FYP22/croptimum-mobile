# Android full-prefill baseline

This benchmark runs synthetic Planner, Synthesizer and Judge prompts through one shared local model, followed by a repeated Planner call. Every call uses full prefill. The Synthesizer and Judge fixtures exercise the inference host and are not the production deterministic components. The Planner fixture asks for a compact two-task plan, uses a grammar limiting syntax and available operations, and is scored against its expected operations and arguments. It is not the Assistant's production prompt or grammar.

Build a debug APK from apps/mobile using the benchmark entry point and the normal Android setup:

```powershell
$env:ORG_GRADLE_PROJECT_includePestBundle='false'
flutter build apk --debug --target lib/kv_baseline.dart --target-platform android-arm64
```

Use android-x64 for the emulator. Install and provision the local model through the regular app first. The runner installs the benchmark APK over the existing app and checks the installed model hash. The app retains one loaded model throughout the trace. The benchmark APK uses the same package ID as the normal app, so reinstall the regular APK after the experiment.

```powershell
python evaluation/slm/android_kv_baseline.py --serial DEVICE_SERIAL --apk apps/mobile/build/app/outputs/flutter-apk/app-debug.apk --model-sha256 9acfc1e001311f34b4252001b626f2e466d592a42065f66571bff3790d4e1b14 --output .dart_tool/kv-baseline.json
```

Pass --adb with the Android SDK adb executable path when it is not on PATH. If the same APK is already installed, --already-installed skips installation; the operator must verify that it matches the supplied APK. A separate app process is started for each invocation. The model file and OS file cache remain uncontrolled across runs. Run multiple repetitions and preserve each output under a distinct filename.

The JSON contains the APK, model and fixture-source hashes, device properties, configuration, synthetic outputs, per-call status and timings, Planner correctness, sampled PSS/RSS and the process RSS high-water mark when Android exposes them. Fixture-source hash describes the local source at collection time; the APK hash identifies the tested build. Sampling starts after process discovery, so app startup peaks may be missed. A null memory value means that the platform did not provide a readable measurement. The polling interval excludes the time taken by each sample. The JSON records partial results if the run times out or the app exits.

For later comparisons keep the benchmark fixture, runtime build, device conditions and model-residency policy matched. Record the repository commit, phone RAM, thermal conditions and power state alongside each run. These results do not measure task or final-answer quality beyond the included Planner fixture.
