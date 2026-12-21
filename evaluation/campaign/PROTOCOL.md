# Operating protocol (version 0.1.0, draft, not frozen)

## 1. Unit of analysis and design

* Independent unit: the **trace** (one ordered role/workflow sequence, e.g. `dev-switch-1`). Calls inside a trace share state and are not independent samples; repetitions of a trace are reduced to their median per (device, scenario, trace, arm).
* Design: every trace is run under every arm on every device; arm order per block rotates through a seeded Williams design (seed in each manifest). Matched inputs: workload and evidence hashes must be identical across arms of a block; `analyze` flags a block that differs.
* Arms: `full_prefill`, `all_resident`, `fixed_on_demand`, `fixed_budget`, `adaptive`. Precise arm semantics (eviction rules, context capacity) are owned by the adaptive KV thread (`docs/team/adaptive-kv-cache-development-handoff.md`); the runner only checks that the backend reported the planned mode. A smaller arena is a separate allocation condition, not a variant of an arm.
* Held-out set: `workloads/heldout-v1.json` must not be edited after inspecting final outcomes. `freeze` pins plan, workloads and evidence by hash before collection.

## 2. Pre-registered analysis rules (set before held-out runs)

* Report counts and rates of completed, failed, timed out, partial, infeasible, nonconforming and abstained runs per arm; failures stay in the tables.
* Per device and scenario: median and quartile spread across traces; paired difference versus `full_prefill` on the same trace.
* Interval estimates: percentile bootstrap of the median paired difference, reported only with at least 8 paired traces (`MIN_TRACES_FOR_INTERVAL`); otherwise "no interval". The final trace count per device has **not** been chosen yet; it must be set, with rationale, at freeze time (open item O-1).
* Cache output parity with full prefill checks inference-state correctness only. It is not an answer-accuracy measure.
* Partial or abstained results: an abstention is a valid terminal outcome, counted as abstained, never as success; it is scored as "no answer" for answer quality and is compared across arms as a rate. A timed-out or partial run has no quality score. Quality labels come from independently reviewed expectations (workload `expected` blocks, currently `pending_independent_review`).

## 3. Operator procedure per device session

1. Record operator ID, device, build, model hash (the runner also queries them).
2. Charge to 60–90 %, then either keep on the charger for all runs or unplug for all runs; do not mix inside a campaign. Battery saver off.
3. Airplane mode on for controlled-evidence runs (Weather is pinned, no live provider); record it. Live-provider checks are a separate campaign and are never mixed into the comparison.
4. Close other apps; note any notification or call during a run as a deviation.
5. Thermal: wait until `thermalStatus` is 0 (none) and battery temperature has been stable for 5 minutes; allow at least 3 minutes cool-down between runs and again if status exceeds 1. The runner records the reading before each run; a run started outside the limits is a protocol deviation, written to `deviations` by the operator.
6. Do not assume a condition holds because it was requested: the recorded reading is the evidence.
7. Process state: each run is `process_cold` (force-stop, fresh process) unless the plan says `model_loaded`. A process restart does **not** flush the Android OS file cache; every manifest says `osFileCache: uncontrolled`. Label first versus repeated checkpoint reads by actual sequence.
8. Emulator pilot: `isEmulator: true`; such runs are rejected for the `final` stage.

## 4. Memory sampling

Method: `dumpsys meminfo <pid>` plus `/proc/<pid>/status`, one `adb shell` call per sample. Every sample stores start/end monotonic ns, so the effective interval and cost of each read are visible. Peaks between samples and startup peaks before process discovery can be missed (`firstSampleDelayMs` is reported). `VmHWM` is the kernel high-water mark, not a sampled PSS peak.

Overhead: run a small matched pilot twice (`sampling.enabled` true/false), then `python campaign.py overhead --sampling-on A --sampling-off B`. With few runs the result is indicative only. This pilot has **not** been run on a device yet (open item O-2).

## 5. Time base

Within the app, durations come from monotonic clocks (`Stopwatch`; `KvEvent.atUs` from the resource monitor clock). The host stamps each event on arrival with its monotonic ns and UTC time; logcat `-v epoch` gives the device wall time per line. `actual.json.clockAlignment` records device-minus-host offset with a round-trip uncertainty (best of 5). Cross-process alignment is only as good as that uncertainty; durations are never computed across the two clocks.

## 6. Energy

Not measured. Battery percentage and thermal status are not energy measurements. Energy fields stay `unavailable` until an external meter or calibrated counter protocol is added.

## 7. Data policy

Research events hold identifiers, counts, timings and enumerations. Not stored: raw questions, images, precise locations, full prompts, findings, model output or checkpoint contents. The current fixtures and workloads are synthetic and shareable; the older baseline's logged generated text applies only to its synthetic fixtures. For real or sensitive cases use opaque IDs.

## 8. Deviations

Any departure (thermal, charging, interrupted run, rebuilt APK) goes into the run's `deviations` list by the operator and is reported with the results. Repeats are new run IDs with a reason; the original stays.
