# LFM2 multi-role residency feasibility probe

This debug-only experiment checks whether the pinned Android llama.cpp runtime can keep multiple LFM2 sequence states, remove one complete sequence without disturbing others, and reuse the remaining states. The Planner instructions come from the production prompt builder with a synthetic one-operation catalog. The Synthesizer and Judge instructions are short synthetic role prompts, not the app's deterministic implementations. The two prompt variants per role identify a common prefix for the controlled fixture; this is not a general production checkpoint validation method.

The probe loads one LFM2-700M Q4_K_M model. It creates a unified context with three sequence IDs and requests 2,048 then 1,024 token capacities in the same process. At each capacity it obtains a full-prefill greedy reference for each role, prefills all three independent prefixes, removes the Synthesizer sequence, and compares continuations for the Planner and Judge with their references. It tests suffix trimming after generation and removes the larger Planner sequence separately. The final four-sequence context retains three prefixes while copying a prefix into a fourth working sequence for inference. It checks repeated Planner use, another role, source positions and output parity.

Android process memory is observed at phase boundaries and sampled externally. Reported PSS, RSS, anonymous RSS, file RSS, private dirty memory and swap describe the whole process. Removing a logical sequence does not necessarily release the runtime's arena. Releasing or resizing a context is a separate operation and the model remains loaded. Sampling begins after process discovery, so startup peaks can be missed.

## Initial emulator observations

The production-builder fixture yielded prefix lengths of 350, 39 and 41 tokens. In two successful three-sequence emulator runs, all three prefixes were present and removing the 39-token Synthesizer sequence preserved the other sequence positions. The 12-token Planner and Judge continuations matched their respective full-prefill references at both context capacities. In the expanded run, deleting the Planner's state also succeeded and preserved the Judge position. Attempts to trim generated suffixes back to the original prefix returned false for the tested Planner and Judge states in both contexts.

In one expanded run, after three prefixes were resident, evicting the Synthesizer changed PSS from 713,425 to 713,509 KiB in the 2,048-token context and from 699,372 to 699,424 KiB in the 1,024-token context. In both cases RSS remained unchanged at the immediately adjacent measurements. Evicting the Planner after generation also left RSS unchanged at the adjacent snapshots. These observations show no immediate physical RAM drop for these evictions; small PSS fluctuations and retained arena capacity limit attribution.

At the context-allocation snapshots, the 2,048-token context used 710,094 KiB PSS and 184,556 KiB anonymous RSS, while the later 1,024-token context used 686,407 KiB PSS and 163,696 KiB anonymous RSS. File-backed RSS and swap also differed. The capacities were always tested in the same order in one process, so this is a preliminary observation, not a controlled estimate of the benefit of dynamic arena resizing. The 2,048-token context's PSS fell from 711,959 to 674,047 KiB after context release in that run, while model weights remained loaded.

The emulator had swap activity and its OS file cache was uncontrolled. These are feasibility measurements, not Pixel 6 or Pixel 7 Pro results. [Raw three-sequence run](../../.dart_tool/lfm2-multirole-planner-final.json). The earlier confirmation is in [this raw run](../../.dart_tool/lfm2-multirole-planner-run1.json); its APK predates the trim and large-prefix eviction checks.

### Repeated use with a working sequence

In a separate four-sequence emulator run, the probe held all three prefixes in memory and copied a selected prefix into a fourth sequence before generation. Two consecutive Planner uses and one Judge use each produced the same 12 token IDs as their full-prefill references. All three source sequence position bounds remained unchanged, and the working sequence was removed after each call. This is a feasibility check for those fixtures, not yet the adaptive controller or a comprehensive proof of copy behavior under every model, runtime or concurrency condition.

The three-resident snapshot had 716,449 KiB PSS. The first working-copy-ready snapshot had 716,541 KiB PSS. These are process snapshots, not an isolated measurement of the working sequence's actual allocation. Peak sampled process PSS was 725,122 KiB over this separate run. [Raw working-copy run](../../.dart_tool/lfm2-multirole-copy-final.json).

## Run

Provision the LFM2 model using the normal app first. From apps/mobile, build and install a debug APK:

```powershell
$env:ORG_GRADLE_PROJECT_includePestBundle='false'
flutter build apk --debug --target lib/kv_multi_probe.dart --target-platform android-arm64
adb -s DEVICE_SERIAL install -r build/app/outputs/flutter-apk/app-debug.apk
```

Use android-x64 for the emulator. From the repository root:

```powershell
python evaluation/slm/android_multi_probe.py --serial DEVICE_SERIAL --apk apps/mobile/build/app/outputs/flutter-apk/app-debug.apk --output .dart_tool/lfm2-multirole.json
```

Use --adb to provide the SDK adb path if needed. The supplied APK is recorded by hash but the runner does not independently verify that it matches the installed APK. Its fixture-source hash records the source at collection time. The debug APK uses the normal app package ID; reinstall the normal app after the experiment. Raw files under .dart_tool are local and ignored by Git.

To run only the working-copy experiment, add `--dart-define=KV_MULTI_COPY_ONLY=true` to the Flutter build and pass `--copy-only` to the Python runner. The output then records the four-sequence context without the two three-sequence capacity comparisons.

## Limitations

The probe uses a debug-only channel and does not enable adaptive caching in the Assistant. The model is kept loaded, but contexts are deliberately released and recreated by the experiment. Comparisons do not measure full workflows, checkpoint restoration or user-perceived turn latency. The 12 generated tokens are used for controlled parity, not an accuracy assessment. The actual Assistant currently has one active local SLM role, so multi-role calls here are synthetic.
