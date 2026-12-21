# Implementation handoff: common experimental setup

## 1. Assignment

Build the repeatable experimental infrastructure needed to evaluate the Croptimum mobile–cloud multi-agent system, starting with the adaptive fixed-role KV-cache study. The infrastructure must run against the **actual Croptimum mobile app and its normal inference/orchestration interfaces**. It must make the experiments reproducible, preserve failures and raw measurements, and produce evidence that can be used in a journal paper.

The final study targets a **Pixel 6 (8 GB RAM)** and a **Pixel 7 Pro (12 GB RAM)**. First make the setup testable with fakes and an Android emulator. Physical-phone collection is a separate, coordinated milestone; do not present emulator observations as phone results or manufacture missing results. A handset of each model provides two specific device results, not a statistically representative sample of all phones.

This handoff covers the common setup and the readiness of evaluation paths. Another agent may be developing the adaptive cache controller and native role residency using `docs/team/adaptive-kv-cache-development-handoff.md`. Coordinate changes to shared APIs and files; avoid implementing a second controller or overwriting their work. In particular, the benchmark must observe and select the real supported policy, not substitute a simulated policy and report it as native adaptive caching.

## 2. Starting point and required reading

Start by checking the current branch, commit, `git status`, existing worktrees, running tasks and applicable `AGENTS.md`. The working tree may contain uncommitted and untracked code and earlier experiment artifacts; preserve them. These notes describe the state observed when this handoff was written, not a promise about the current branch.

Read, in order:

1. `AGENTS.md`, `docs/research/journal-evaluation-and-development-plan.md` sections 2–4 and `docs/team/adaptive-kv-cache-development-handoff.md`.
2. `evaluation/slm/ANDROID_KV_BASELINE.md`, `evaluation/slm/android_kv_baseline.py`, `apps/mobile/lib/kv_baseline.dart`, the other `evaluation/slm/ANDROID_*` probe descriptions, and their runners. The baseline records model/APK hashes, some configuration, timing events and sampled PSS/RSS for a synthetic **full-prefill** trace. It is not yet the final real-workflow policy comparison; its fixtures are not the production end-to-end workflow. Do not delete or mislabel the earlier results.
3. `apps/mobile/lib/app/assistant_composition.dart`, `assistant_turn.dart`, `turn_composition.dart`, `turn_timing.dart`, `android_slm_backend.dart` and, if present, `android_residency_backend.dart`. Follow the actual Planner → specialist execution → Synthesizer → Judge path, its error/fallback handling, and the selected cache mode.
4. `packages/croptimum_local_ai/lib/src/slm/` and `lib/src/kv_cache/`, including `role_kv_controller.dart`, `kv_ledger.dart`, `role_residency_backend.dart` and `kv_events.dart`; `packages/croptimum_contracts/lib/src/device/resource_snapshot.dart`; and the Device Runtime README. Recheck whether a given backend capability is implemented and qualified. Some status documents may lag code changes.
5. `packages/croptimum_orchestration/lib/src/workflow_executor/workflow_executor.dart`, placement code and `docs/REMAINING_TASKS.md`, especially the existing deadline and unknown-memory concerns.

**Known caveats:** The local LFM2 emulator probes support limited feasibility only. Sequence deletion in a fixed arena did not immediately reduce RSS. The SLM Synthesizer produced an unsupported phrase in one synthetic test; the semantic Judge abstained. One normal Assistant weather test encountered network timeouts. The final protocol must make these outcomes visible, not count them as valid answers or successful cache-policy results.

## 3. Expected deliverables

Deliver a reproducible runner, configuration manifest, structured events, memory sampler, controlled workloads/evidence, analysis tool, operating protocol and automated tests. Put reusable experimental code and instructions under `evaluation/`, with narrowly scoped instrumentation in the owning app/package modules. Update README files with exact commands, prerequisites and artifact locations. Keep generated run outputs, model weights, private data and checkpoints out of Git unless explicitly authorized.

Create a short `evaluation/.../README.md` entry point for another researcher: prerequisites, model provisioning, clean build, emulator pilot, physical device preparation, workload and policy selection, run command, output interpretation, troubleshooting and restoration of the normal app after any debug-harness installation. If the APK shares the production package ID, document how it is installed and restored without deleting the user's app data.

## 4. Workstream A: settle boundaries and verify the measured workflow

1. Inventory the current implementation and write down what is ready, provisional or blocked: real Planner, local specialists, the SLM Synthesizer/Judge, the deterministic evidence gate, disk checkpoint handling, native resident reuse, policy selection, monitor wiring and event capture. Identify which features are only active in debug mode and whether native `stateVerified` is true for the specific model/runtime/context being tested.
2. Agree with the adaptive-cache owner on a small integration contract: select a policy arm; initiate an actual workflow/trace; observe the selected **and actual** cache paths; capture decision reasons and native capabilities; terminate a run; export results. Reuse existing interfaces and resource monitoring. The harness must not create a second model, controller or monitor merely to collect metrics.
3. Add a development readiness scenario through the real Assistant composition, Planner, validation, executor, Blackboard, specialist workers, Synthesizer and Judge. Use synthetic, shareable inputs and a versioned controlled Weather response so no live provider availability changes the main comparison. Verify that each expected role actually executes; record keyword-planner fallback, deterministic-gate skips, missing models, unavailable operations, abstentions and timeouts explicitly.
4. A real-model test that reaches both SLM finalization stages may still abstain. Preserve the outcome and diagnose quality separately; do not call it a successful answer or modify the test to force PASS. Use fakes for fast automated tests and LFM2 on an emulator for integration feasibility. Do not claim that the real three-role workflow is ready for the final campaign until the readiness criteria pass.
5. If another feature is not available (for example, native multi-role residency, cloud delegation or a specialist), mark the affected arm/scenario **blocked or infeasible** with an explicit reason. Complete independent harness work. Do not silently replace the missing feature with a fake in an experimental result.

## 5. Workstream B: protocol, manifest and runner

### 5.1 Define and freeze a versioned run specification

Create a machine-readable, versioned configuration format. It must identify:

- experiment ID, protocol version, operator and start time; run/trace IDs and the independent analysis unit;
- device serial or pseudonymous ID, model, SoC, reported installed RAM, Android build/API, available storage and ABI;
- repository revision and dirty state, APK hash, model filename and SHA-256, runtime revision/build flags, tokenizer/template, context/sequence capacity, KV representation, CPU thread count, decoding/seed/output limits and whether the actual settings were queried or supplied;
- policy arm and its parameters, workload/fixture versions and hashes, controlled evidence version, scenario, run order and repetition, timing limits and failure policy;
- process/model residency and checkpoint setup, first or repeated read label, and an explicit `OS file cache uncontrolled` state unless a defensible method was actually used;
- initial and observed power, charging, battery saver, thermal, network and competing-workload conditions when available, with null plus a reason when not available;
- sampling interval/method, expected outputs and output directory, plus any deviations or interruptions.

Do not silently populate unknown data with assumed values. Distinguish a value compiled into a build, a value reported by the running app and a manually entered value. Validate required fields, reject incompatible or incomplete configurations before a final run, and keep the manifest with each raw run. Pin prompts, model, decoding, trace and policies before held-out collection. Record fixture-source and built-APK hashes separately; a local source hash does not prove what an already-installed APK contains.

### 5.2 Implement an orchestrated campaign runner

Extend or reuse the current ADB runner where appropriate. Accept an explicit plan/config file and output directory. Support a dry run and a short emulator pilot without requiring a phone. Verify the selected device, installed APK/build identity and model hash, provision the model using the documented mechanism, and fail visibly on a mismatch. Do not download or commit model weights as part of test output.

For each `(device, scenario, independent trace, repetition, policy)` pair, record the planned and actual arm order. Rotate or counterbalance order, with a recorded deterministic ordering seed; preserve matched scenario inputs and equivalent service data across arms. Clearly distinguish process-cold, model-loaded and checkpoint-read conditions. A process restart does **not** flush Android's OS file cache. Label first/repeated reads according to the actual sequence and do not promise physical cache clearing without a verified method.

Implement configurable bounded timeouts and safe cleanup. Record timeout, partial, failed, unsupported and infeasible runs even if no answer is returned; never replace them with blank successes. Save a manifest and partial events continuously or atomically so a crash or interruption does not erase a run. Use unique paths and avoid overwriting previous artifacts. Do not automatically restart a failed run in a way that conceals the original result; any repeat has its own run ID and reason.

The runner should support the available policies: full prefill, all resident, fixed on-demand, fixed budget and adaptive. Define each arm precisely with the adaptive owner, including eviction rules and context capacity. Check that the backend actually executed the intended arm. If a runtime cannot keep all roles resident, report that arm as infeasible. If a supposedly all-resident arm evicts a role, flag the run as nonconforming rather than silently counting it. Record any smaller-arena comparison as a separate allocation condition.

## 6. Workstream C: timing, outcomes and cache events

Use one documented monotonic clock for durations within each process and define how Android, Dart, native and host-runner timestamps are aligned. Add correlation IDs for campaign, run, turn, role and task attempt without embedding user text. For each relevant event, record start/end or elapsed duration and success/failure/fallback reason:

- app/process startup; model load; prompt construction, rendering and tokenization;
- policy evaluation and overhead; checkpoint creation and file writing; resident copy, disk read/verification/restore; context allocation/release where applicable;
- remaining prefill, first token, generation, cleanup and cancellation;
- task placement/admission, dispatch, worker completion and retries; external-request stages where observable; synthesis, judging and terminal answer/abstention;
- relevant cache capacity, occupied slots, resident roles and actual selected/executed path, with reasons for incompatibility, corruption, fallback and infeasibility.

Include preparation before the native decode clock when calculating end-to-end time to first token. Keep checkpoint construction and warm-run costs separate. Do not add durations of concurrent tasks as if they were sequential. Record both planned path and actual backend outcome; a fallback cannot be counted as the originally requested resident hit. Review `SlmMetrics`, `turn_timing.dart` and `KvEvent` before extending them, and keep debug/research instrumentation optional for normal use.

Research output must not contain raw private questions, images, precise locations, credentials, full prompts, findings or checkpoint contents by default. The current synthetic baseline logs generated text; that is acceptable only for explicitly synthetic, shareable fixtures. For real/sensitive cases use opaque IDs, redacted or independently authorized labels, and document the data policy.

## 7. Workstream D: mobile memory and conditions

1. Sample whole-app PSS and RSS via a documented Android-compatible method, with a monotonic timestamp and exact sampling interval. Capture process RSS high-water mark when available. Add anonymous/file-backed memory and swap observations where Android permits; explicitly record unsupported/unreadable values as null. Separate measured process footprint from estimated cache bytes, logical sequence occupancy and the allocated context/arena capacity.
2. Sample at meaningful phases: startup where feasible, model loaded, context allocation, checkpoint creation/restore, generation, eviction and context release. Record the first sample time; if polling begins after process discovery, startup peaks can be missed. An RSS high-water mark is not the same measure as a sampled PSS peak. Never say a logical eviction reduced physical RAM unless the process measurements show it.
3. Make sampling configurable. Measure overhead with an otherwise matched small pilot with sampling enabled and disabled; report sampling method, intervals, overhead and uncertainty. A slow `dumpsys` call changes effective sampling intervals, and brief peaks may be missed. Preserve individual samples rather than only the maximum.
4. Define a repeatable operator procedure for battery/charging state, battery saver, thermal stabilization and cooldown, network state, background load, app lifecycle, interruptions and environmental observations. Record actual readings and deviations; do not assume the device meets a condition merely because it was requested. Separate live Weather/provider experiments from controlled evidence runs.
5. Measure energy only if there is a suitable external instrument or defensible calibrated counter and a documented time window, sampling method, baseline and limitations. Battery percentage and thermal status alone are not energy measurements. If no valid method is available, store energy as unavailable and omit joule claims.

## 8. Workstream E: datasets, outcomes and analysis

Prepare a versioned development set and a distinct held-out evaluation set. Include repeated same-role calls, role switches, skewed and unpredictable role demand, normal/low/unknown memory conditions, and at least one representative end-to-end task. Include a memory-intensive specialist operation if its implementation and resource budget are available. Pin external provider responses for the primary controlled comparison and report any live-service checks separately. Do not modify the held-out set after inspecting final outcomes.

For each independent trace, preserve task/turn success, plan validity, whether all expected roles ran, semantic Judge decision, abstention, failures, fallback, data/evidence gaps and deadline outcomes. Create independently reviewed expected operations, key facts, numerical values, units and limitations for the evaluated cases. Cache output parity against full prefill checks inference-state correctness; it is **not** an independent measure of answer accuracy. Test unsupported additions, omitted caveats and number changes. Define how a partial or abstained result is scored before collection.

Add an analysis command that consumes raw run artifacts and manifests without rewriting them. Validate schema and pair IDs, identify mismatched workloads/configurations, show missing arms and excluded/nonconforming records with reasons, and keep failures visible. Report counts, completion/failure/abstention rates, median and spread, paired differences by device and scenario, and uncertainty intervals only when supported by the sample. Do not treat multiple calls in one trace as independent samples. Choose and document aggregation and sample-count rationale before held-out runs.

Create outputs suitable for paper figures and tables: peak physical memory versus latency; cache path/role residency timeline; preparation/prefill/generation breakdown; correctness and failure rates; and checkpoint setup cost with break-even reuse when it can be estimated. Include energy only when valid measurements exist. Distinguish ordinary process variation, logical slot reuse, actual measured physical memory and adaptive arena allocation. Preserve negative and inconclusive outcomes.

## 9. Workstream F: correctness gates before final collection

The following are not optional merely because a pilot produces timing numbers:

- Review and fix or explicitly bound the known executor race in which placement or input resolution finishes after the turn deadline. Recheck deadline and cancellation immediately before claiming/dispatching, settle any attempt that cannot start, and add tests for delayed placement and delayed input resolution. Coordinate with the orchestration owner.
- Review local placement/admission with unknown, stale or changing resource observations and simultaneous allocations. Add tests that show infeasible work does not start and that available memory is not assumed unlimited. Coordinate the shared resource/reservation contract with the adaptive owner rather than implementing conflicting budgets.
- Test model absence, corrupted/incompatible checkpoints, failed restore and clean fallback, cancellation during prefill/generation followed by a clean request, invalid plan, model timeout, Judge abstention, disconnected network, and terminal outcome. An invalid checkpoint is never a hit.
- Confirm real Android support and role-state parity before evaluating resident reuse. Compare complete deterministic output tokens and valid structured results against full prefill for representative real role prompts. A narrow synthetic prefix probe alone does not establish correctness for all roles or a phone.
- If a readiness issue cannot be fixed within scope, document exactly which arm or measurement it blocks and use the remaining work only as a pilot. Do not call the experiment publication-ready.

## 10. Suggested implementation sequence

1. **Inventory and protocol:** inspect the current checkout and coordinate policy/worker ownership. Write a short capability and blocker matrix; define the manifest, trace identity and policy semantics.
2. **Instrumentation:** add correlated timing/outcome/cache events, explicit actual paths and privacy-safe logs. Verify with fake backends and existing tests.
3. **Controlled workflow:** add pinned synthetic inputs and versioned Weather evidence; demonstrate all three roles with a fake model, then an LFM2 emulator pilot without claiming accuracy.
4. **Runner and measurements:** add campaign execution, validation, paired/rotating order, resilient partial output, PSS/RSS and supported memory breakdowns. Record conditions and sampling overhead.
5. **Correctness and policy readiness:** close or bound the deadline/resource issues and integrate with the adaptive owner's qualified backend. Run failure and parity checks. Mark missing arms infeasible.
6. **Analysis and dry run:** produce paired summaries and draft figure data from known test fixtures. Validate that failures and mismatched artifacts are handled correctly. Perform a small emulator pilot and document results as pilot-only.
7. **Freeze and handoff:** document remaining blockers; agree sample size, workloads and controls before collecting the final Pixel 6/7 Pro campaign. Run physical-phone experiments only when the app, policies, correctness checks, phone access and protocol are ready.

## 11. Acceptance criteria

- [ ] Another developer can run the documented fake tests and a short emulator pilot from a clean checkout, without private computer-specific paths.
- [ ] The campaign runner exports a validated manifest and raw events/samples for every planned arm, including partial, infeasible and timed-out cases, without overwriting prior runs.
- [ ] A real Assistant fixture reports Planner, specialist, Synthesizer and Judge execution truthfully, including a skipped stage or abstention; full-prefill versus cache output parity is tested separately from answer correctness.
- [ ] The runner demonstrates matched device/scenario inputs and rotated arm order. The physical-phone evaluation protocol is written and the final configuration is frozen before collection.
- [ ] PSS/RSS and other supported memory measures include timing and sampling limitations; physical memory, logical slots and arena allocation are not conflated. Sampling overhead has a documented pilot.
- [ ] Configuration and run artifacts capture model/APK hashes, runtime/context/thread/decoding settings, device and relevant observed conditions, plus missing-value reasons. No unsupported energy or RAM-saving claim is made.
- [ ] Deadline and unknown-resource scenarios are fixed and regression tested, or their impact and blocked scenarios are explicitly documented.
- [ ] The analysis tool reports paired results, variability and failures without treating repeated calls as independent traces; correct conclusions do not depend on an expected positive result.
- [ ] App/package unit and integration tests, runner/analysis tests, targeted static analysis and an Android build are run; report exact commands and failures. External device/network absence must not prevent fake-based automated tests.
- [ ] The handoff includes commands, changed files, sample artifact schema, test outcomes, unresolved blockers, protocol deviations and what remains before Pixel 6/7 Pro runs. Do not update a task to completed simply because a scaffold or emulator pilot exists.
