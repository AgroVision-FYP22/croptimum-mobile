# Experimental campaign setup

Reproducible infrastructure for the Croptimum mobile–cloud evaluation, starting with the adaptive role KV-cache study. Pure Python 3.10+ (standard library only) on the host; the app side is in `apps/mobile/lib/research/`.

**Status: scaffold plus pilot tooling. Not publication-ready.** Read [READINESS.md](READINESS.md) for what is ready, provisional and blocked, and [PROTOCOL.md](PROTOCOL.md) for the operator procedure. Emulator output is feasibility evidence only. Pixel 6 and Pixel 7 Pro are two specific devices, not a sample of phones.

## Layout

| Path | Purpose |
|---|---|
| `campaign.py` | CLI: `validate`, `freeze`, `plan`, `run`, `retry`, `analyze`, `overhead` |
| `croptimum_campaign/` | spec validation, plan expansion, Williams-design arm order, runner, ADB driver, sampler, derivation, analysis |
| `plans/` | campaign plans (`emulator-pilot.json`) |
| `workloads/` | versioned `dev-v1` and `heldout-v1` traces (synthetic, shareable) |
| `evidence/` | pinned Weather responses (`weather-controlled-v1`) |
| `tests/` | `python -m unittest discover -s tests` (no device, no network) |
| `runs/`, `analysis/` | generated; ignored by Git |

## Automated checks (no device needed)

```powershell
cd evaluation/campaign
python -m unittest discover -s tests
cd ../../packages/croptimum_orchestration; dart test; dart analyze
cd ../../apps/mobile; flutter test test/research_readiness_test.dart test/assistant_turn_test.dart
```

## Prerequisites

* Android SDK platform-tools (`adb`, or pass `--adb PATH`); Flutter 3.50.3; Python 3.10+.
* The Qwen3-0.6B Q4_K_M model provisioned into the app by the app's normal mechanism (never committed). Its SHA-256 goes in the plan.
* A **debuggable** harness APK (the model hash is read with `run-as`).

## Clean build

Build with the research flag and, for a policy arm, the KV mode that the adaptive owner's build supports:

```powershell
cd apps/mobile
$env:ORG_GRADLE_PROJECT_includePestBundle='false'
flutter build apk --debug --target-platform android-x64 --dart-define=CROPTIMUM_RESEARCH=true --dart-define=CROPTIMUM_TRACE_TIMINGS=true --dart-define=CROPTIMUM_KV_MODE=fullPrefill
```

Use `android-arm64` for phones. `CROPTIMUM_KV_MODE` is compile-time, so each arm currently needs its own build (or an app-side runtime switch, see READINESS B-3). Record each APK's SHA-256 in the plan (`build.apkSha256`). The runner compares it with the hash **read from the device** and refuses to run on a mismatch. A local source hash does not prove what an installed APK contains.

## Dry run and pilot

```powershell
cd evaluation/campaign
python campaign.py validate plans/emulator-pilot.json
python campaign.py plan plans/emulator-pilot.json            # expand, show arm order
python campaign.py run plans/emulator-pilot.json --out runs/pilot1 --dry-run      # manifests only
python campaign.py run plans/emulator-pilot.json --out runs/pilot1-fake --driver fake   # plumbing check, synthetic data
python campaign.py run plans/emulator-pilot.json --out runs/pilot1 --driver adb --serial emulator-5554 --apk PATH_TO_APK
python campaign.py analyze runs/pilot1 --out analysis/pilot1
```

`--driver fake` output is tagged synthetic and excluded by `analyze` unless `--include-synthetic` is passed. It never counts as a result.

Declared-unsupported arms (see `declaredCapabilities` in the plan) are written as `infeasible` results with their reason; they are not launched and not dropped.

## Physical device preparation

Follow PROTOCOL.md section 3 (battery, charging, battery saver, thermal stabilisation, network, background load). The runner reads and records the actual values. Provide `device.model`/`installedRamMb` in the plan so a wrong phone is detected before any run.

## Selecting workloads and policies

The plan lists workload files, optional scenario filters, `arms`, `repetitions` and `orderSeed`. Arm order per block (device, scenario, trace, repetition) follows a seeded Williams design so every arm appears equally often in each position and, for an even number of arms, after every other arm equally often. Planned and actual positions are in each manifest.

Final collection additionally needs a frozen protocol: `python campaign.py freeze PLAN --output frozen.json`, then `run ... --frozen frozen.json`. Any later change to the plan, workload or evidence file makes the run refuse to start.

## Output (per run, never overwritten)

```
runs/<campaign>/<runId>/
  manifest.json        validated run spec (croptimum.runspec/1) written before launch
  actual.json          what the driver queried: device facts, installed APK/model hashes, conditions, clock alignment
  events.jsonl         croptimum.event/1 records, fsynced per line (partial runs survive a crash)
  memory_samples.jsonl every sample with start/end monotonic ns and read cost
  result.json          croptimum.runresult/1: status, reason, arm verification, metrics, outcome, memory summary
```

`status` is one of `completed, failed, timeout, partial, infeasible, unsupported, nonconforming, interrupted`. A repeat of a failed run is a new run ID with a recorded reason (`retry`); nothing restarts automatically. A run directory without `result.json` (crash) is recorded as `interrupted` on resume, not re-run.

### Interpreting results

* `armVerification` compares the planned arm with the `mode` the backend reported in `KvEvent` records. `unverified` (no policy events), `mismatch` and `nonconforming` runs are excluded by `analyze`, with reasons in `excluded.csv`.
* A fallback (`path` differs from `backendPath`) is never counted as a resident hit.
* `memory.peakSampledPssKiB` is a sampled value; `processRssHighWaterKiB` (VmHWM) is a different measure. Logical slot occupancy and arena capacity come from `KvEvent` fields and must not be read as physical memory.
* Durations are summed only over sequential calls. Concurrent tasks are not added.
* Energy is `unavailable`; no joule claim is made.

## Troubleshooting

* *installed APK hash does not match*: rebuild and pass the same `--apk`, or update `build.apkSha256`. Never edit the plan to match an unknown APK.
* *model hash could not be read*: the APK must be debuggable for `run-as`.
* *expected one app process*: another instance is running; stop it, then retry with a new run ID.
* *unverified arm*: the build did not print `KvEvent` lines (wrong `CROPTIMUM_KV_MODE` or no debug logging).
* Storage is tight on the emulator: check `adb shell df /data` before a run.

## Restoring the normal app

The harness APK shares the production package ID `org.croptimum.croptimum_mobile`. The runner never installs or uninstalls anything. Install with `adb install -r -d APK` (keeps app data and the model). Restore the normal build the same way: `adb install -r` of the regular debug/release APK of the same signing key. Do not `adb uninstall` unless you intend to lose app data and the provisioned model; if signatures differ, back up first and ask the owner of the device.

## App-side events

`apps/mobile/lib/research/turn_outcome.dart` provides `RecordingSlmInference` (observes the one shared model host; no second model or monitor), `buildTurnOutcome` (truthful `turnOutcome` event: roles that ran, planner fallback, gate skips, abstention) and `logResearchEvent` (prints `CroptimumResearch {json}` when built with `CROPTIMUM_RESEARCH=true`). Events carry identifiers, counts and timings, never questions, prompts, findings or checkpoint contents.
