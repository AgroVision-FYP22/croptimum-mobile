# Readiness and blocker matrix (as inspected 2026-12-21, branch `feature/model`, uncommitted)

Status words: **ready** (implemented and tested here), **provisional** (works, needs qualification), **blocked** (do not collect; marked infeasible in plans).

## Capability matrix

| Area | Status | Evidence / reason |
|---|---|---|
| Run spec, validation, freeze, plan expansion, Williams order | ready | `tests/test_campaign.py` |
| Runner: partial/timeout/failed/infeasible/nonconforming recording, no overwrite, no auto-restart | ready (fake driver) | runner tests; not yet exercised against a real app |
| ADB driver (identity checks, conditions, sampling, logcat) | provisional | parsers unit-tested; end-to-end against emulator not run in this change |
| Memory sampler, summary with limitations | ready | tests; overhead pilot not run (O-2) |
| Analysis (paired, per-trace unit, exclusions, figure CSVs, break-even) | ready on fake data | `tests/test_campaign.py` |
| Controlled workflow through real Assistant composition (Planner → Weather → gate → Synthesizer → Judge) with pinned evidence | ready with a **scripted** model | `apps/mobile/test/research_readiness_test.dart` (5 tests). Says nothing about LFM2 quality |
| Same scenario with real LFM2 on emulator | **not run** | needs the harness entry point (B-3); a real run may abstain and must be reported as such |
| Executor deadline race (placement / input resolution finishing after the deadline) | fixed | `workflow_executor.dart` rechecks before dispatch and just before claim; two regression tests that fail without the fix |
| Unknown free memory for model lanes | bounded | existing gate rejects (`gates_test.dart`) |
| Unknown peak-memory estimate with known free memory | **open** | existing gate admits it (`gates_test.dart` "unknown peak does not reject"). Needs an owner decision (B-5) |
| Simultaneous placement allocations / reservations | **open** | no reservation shared between concurrent placements or with the KV controller (B-5) |
| Full-prefill arm | provisional | prior baseline exists; real-workflow trace not run |
| all_resident / fixed_on_demand / fixed_budget / adaptive arms | blocked on KV thread | declared `infeasible` in `plans/emulator-pilot.json` until native multi-role residency is qualified and `stateVerified` holds for the model/runtime/context |
| Real-role parity (full tokens vs full prefill) for representative prompts | blocked | owned by KV thread; not claimed here |
| Cache-path timeline, checkpoint events | provisional | consumes existing `KvEvent`; a `checkpointCreate` research event is not yet emitted by the app |
| Cloud delegation scenario | blocked | not implemented in this harness |
| Memory-intensive specialist | blocked | no implementation; scenario is marked infeasible when the capability is absent |
| Injected low/unknown memory condition | blocked | needs an app-side resource-monitor override (B-4) |
| Energy | unavailable | no instrument |
| Pixel 6 / Pixel 7 Pro collection | not started | needs the items above, frozen protocol, and phone access |

## Blockers and open items

* **B-1** Adaptive/resident arms: wait for the KV thread to qualify native residency; then set the plan's `declaredCapabilities` from the app's `capability` KvEvent.
* **B-2** Real-role state parity against full prefill (complete token streams plus structured results) before any resident arm is evaluated on a phone.
* **B-3** App harness entry: the runner pushes `files/research/run.json` (run id, arm, workload trace) into the app's private directory, but no app code reads it yet, and policy is compile-time (`CROPTIMUM_KV_MODE`). Needed: an entry point (for example `lib/research_harness.dart`) that reads the file, builds the Assistant/host through `assistant_composition.dart`, runs the trace, prints `KvEvent`/`CroptimumResearch` lines and a `{"event":"complete"}` line. Not written, to avoid editing the composition files the KV thread is changing.
* **B-4** Memory-condition injection for normal/low/unknown scenarios.
* **B-5** Shared reservation/admission contract (concurrent allocations, unknown peak estimates), to be agreed with the KV and orchestration owners.
* **B-6** Android build not run in this change: building would overwrite `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`, which the KV thread uses on the emulator. Run it after coordinating.
* **O-1** Number of traces per device and scenario, with rationale, before freeze.
* **O-2** Sampling-overhead pilot (matched on/off) on a device.
* **O-3** Independent review of the expected answers in `workloads/*.json` (`review.status` is `pending_independent_review`).
* **O-4** Quality scoring rubric for unsupported additions, omitted caveats and number changes (needs reviewed expectations).

## Artifact schema (sample)

`manifest.json` (`croptimum.runspec/1`, excerpt): `{"runId","traceId","analysisUnit":"trace","stage","device":{"serial","isEmulator","model":{"value","source","reason"}},"build":{"repository":{"commit","dirty"},"apkSha256":{..},"installedApkSha256":{..}},"model":{"sha256":{..}},"runtime":{"threads":{..},"contextTokens":{..},"decoding":{..}},"arm":{"name","parameters"},"workload":{"sha256","evidenceSha256","scenario"},"schedule":{"orderSeed","armOrder","plannedPosition","repetition"},"residency":{"processState","checkpointRead","osFileCache":"uncontrolled"},"conditions":{...},"sampling":{...},"deviations":[]}`. Every uncertain field is `{"value","source":"queried|compiled|supplied|derived|unavailable","reason"}`; null needs `unavailable` plus a reason.

`events.jsonl` (`croptimum.event/1`): `{"seq","hostMonoNs","hostWallUtc","deviceWallMs?","source","channel":"kv|baseline|timing|research|runner|malformed","payload":{...}}`.

`result.json` (`croptimum.runresult/1`): `{"status","reason","armVerification":{"status","reasons"},"metrics":{"endToEndMs","timeToFirstTokenMs","prefillMs","generationMs","checkpointCreateMs","plannedPaths","actualPaths","fallbackCount","residentHits"},"outcome":{...turnOutcome fields...},"memory":{"peakSampledPssKiB","processRssHighWaterKiB","medianEffectiveIntervalMs","limitations":[...]}}`.

## Test outcomes (this change)

* `python -m unittest discover -s tests` in `evaluation/campaign`: 35 tests, OK.
* `dart test` in `packages/croptimum_orchestration`: 444 passed (includes two new deadline regressions); `dart analyze`: no issues.
* `flutter test test/research_readiness_test.dart test/assistant_turn_test.dart test/turn_composition_test.dart`: 47 passed. `flutter analyze` on the new files: no issues.
* Android build and emulator pilot against the real app: **not run** (B-3, B-6).
