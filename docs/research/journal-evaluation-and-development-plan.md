# Journal evaluation and development plan

**Status:** Working plan based on the supplied introduction, related-work and methodology drafts and the mobile repository's current working tree. Experiments and development items below are proposed unless explicitly identified as completed. Freeze the paper's scope and experimental protocol before collecting the final results.

## 1. Research scope and decisions

The paper investigates resource-adaptive mobile–cloud multi-agent execution through three mechanisms:

1. Resource-adaptive retention, loading and eviction of fixed agent-prompt inference states.
2. Placement of eligible tasks across mobile and cloud implementations under resource and connectivity constraints.
3. Selective re-execution of affected tasks after user corrections.

Croptimum supplies representative agricultural workflows. The principal contribution is adaptive management of fixed role-prompt caches. The model remains governed by the same residency policy across cache comparisons. The system also needs sufficient task and answer quality to support its systems conclusions.

**Scope decision:** The study focuses on adaptive loading and retention of fixed, user-free role prompts. Revision-sensitive session checkpoints, prediction of surviving prefixes after edits, and bounded graph-level placement search have been removed from the planned contributions. Selective task re-execution after corrections remains in scope. Exact token and runtime compatibility checks remain necessary when reusing fixed prompts.

**Physical arena selection remains under consideration.** A runtime may keep a fixed memory arena allocated even after a sequence is evicted. The LFM2 feasibility test will measure actual process memory, logical occupancy and the costs of different capacities. The team will decide whether dynamic capacity selection is necessary and feasible after that test. Until then, do not present adaptive resizing as implemented or as a demonstrated contribution.

## 2. Current starting point

- The Android Assistant runs LFM2-700M Q4_K_M through the Local SLM Host. The Android backend can create and restore verified fixed Planner-prefix checkpoints on demand and clears active state between requests. The Dart adaptive policy does not yet control native in-memory retention or physical reclamation.
- The separate KV Cache Lab demonstrated checkpoint save and restore with Qwen3 on an emulator. Its results establish feasibility for that model and runtime configuration, not LFM2 or the integrated app.
- A debug-only LFM2 probe saved and restored a Planner-builder fixture across an emulator process restart. Two fixture continuations matched full-prefill token IDs, and changed-prefix and truncated-file checks used explicit full-prefill fallbacks. The Android host subsequently gained checkpoint identity and integrity checks; physical-phone validation and broader prompt coverage remain open. [Probe details](../../evaluation/slm/ANDROID_LFM2_CHECKPOINT_PROBE.md)
- A separate emulator probe held three LFM2 role states in one context and confirmed independent whole-sequence eviction and 12-token continuation parity for the tested fixtures. Eviction did not immediately reduce RSS. Suffix trimming returned false; a separate four-sequence probe preserved resident prefixes using a working-sequence copy for three calls. Physical-phone validation and production integration remain open. [Multi-role probe](../../evaluation/slm/ANDROID_LFM2_MULTIROLE_PROBE.md)
- The app includes the Planner, validator, workflow execution, Blackboard, Resource Monitor, phone-side Weather and optional Pest integration. Weather requires connectivity. With a model supplied, finalization uses a deterministic evidence gate followed by SLM synthesis and semantic judging; this new path still needs real-model and physical-device validation.
- Dependency and versioning foundations exist. User corrections still need to be connected to the active Assistant workflow.
- Task-level Hybrid cloud delegation, shared worker contracts and recovery remain to be integrated. Disease is available in a separate harness; Soil and History are pending.
- An LFM2 emulator timing pilot used a single Weather question and is useful for setup, not a physical-device or general quality result. The Qwen3 trial hit the Planner deadline and fell back to keywords; those fallback durations are not completed Qwen inference times.

See [implementation methodology](../IMPLEMENTATION_METHODOLOGY.md), [remaining development tasks](../REMAINING_TASKS.md), and the broader [evaluation protocol](evaluation.md) for details. Recheck the branch and commit before experiments because these descriptions refer to a working snapshot.

## 3. Common experimental setup

### Evaluation

- Use at least one physical Android phone. A second device from another memory and performance class strengthens generality; identify results by exact device rather than generalizing from a single handset per class.
- Record SoC, installed RAM, OS, storage, app and runtime revisions, model artifact and hash, context and KV settings, CPU threads, power state, temperature and network setup.
- Freeze prompts, model, decoding, workloads and policies before held-out runs. Use the same requests and equivalent service data across comparison arms.
- Pair runs by device and scenario, rotate policy order, distinguish process-cold from model-resident runs, and record first and repeated checkpoint reads without assuming process restart clears the OS file cache.
- Report median, spread and paired differences, along with counts, failure rates and uncertainty where sample size supports it. Keep unsupported, infeasible, timed-out and partial cases visible. Use independent conversations or traces as the analysis unit, not repeated calls from the same trace treated as independent samples.
- Separate setup and checkpoint precomputation from steady-state measurements. Record available thermal and battery information. Measure energy only with an appropriate instrument or calibrated method and report the method.
- Keep research logs free of raw questions, images, precise locations, credentials and checkpoint contents unless explicitly authorized. Preserve raw measurements and configuration manifests for analysis.

### Required development and preparation

- [ ] Create a repeatable runner and configuration manifest for device, model, policy, trace, run order and output artifacts.
- [ ] Add or verify timestamps for model load, prompt preparation, cache operations, inference, task dispatch, network operations and terminal response; include failures and fallback reasons.
- [ ] Add sampled whole-app PSS/RSS and relevant anonymous-memory, swap and cache-capacity observations. Quantify sampling overhead and acknowledge that short peaks may be missed.
- [ ] Prepare controlled workloads and frozen or versioned external evidence, with a separate live-service test where useful.
- [ ] Establish thermal, connectivity and competing-workload procedures, plus a way to record actual conditions and interruptions.
- [ ] Fix or explicitly bound known correctness issues that affect measured paths, including dispatch after the turn deadline and placement admission under unknown or changing resource conditions.

## 4. Adaptive KV-cache management

### Question and comparisons

Does adapting fixed role-cache residency to available resources and anticipated use improve the physical memory–latency trade-off?

| Policy | Comparison behavior |
| --- | --- |
| Full prefill | Recompute each full prompt without cross-call prefix reuse. |
| All resident | Keep all eligible role prefixes resident when feasible. |
| Fixed on-demand | Keep at most the current or most recently used role, restoring on a switch. |
| Fixed budget | Use a predetermined budget and a simple policy such as least recently used. |
| Adaptive | Select compatible resident reuse, disk restoration or prefill and manage inactive residency using resource observations and expected role demand. |

Use matched model weights, model residency rule, decoding, role prompts, trace and compatibility checks. Report context capacities and actual allocations, including infeasible all-resident cases. A same-arena comparison distinguishes reuse of logical slots from a smaller-arena comparison that may change physical allocation. Evaluate the actual SLM Planner, Synthesizer and Judge workflow once validated; label synthetic role-prompt harnesses separately.

### Workloads and measurements

- Compare repeated calls to one role, frequent switches, skewed role frequency, unpredictable switches and changing memory pressure. Include an SLM call alongside a memory-intensive specialist task when available.
- Measure peak app PSS/RSS, anonymous memory and swap, allocated capacity and occupied slots, checkpoint bytes and I/O, restore and remaining-prefill time, time to first token, generation and end-to-end latency, cache hit and eviction counts, fallback reasons, controller overhead and failed completions. Include joules per run if reliably measurable.
- Report initial checkpoint construction and writes separately, then estimate the number of successful reuses needed to recover setup costs. Include context recreation or restore staging overhead where incurred.
- Check restored output against full prefill under deterministic decoding and fixed inputs. Test restart, role switches, changed tokens and runtime settings, missing or corrupt checkpoints, capacity limits and cancellation. Invalid or incompatible state must never count as a hit.
- Plot memory versus latency, provide a timeline of cache residency and pressure, and show restore/prefill/generation breakdowns. Interpret slot eviction separately from reductions in measured physical memory.

### Required development

- [ ] Extend the successful emulator probe of LFM2 native state serialization and restore to physical phones, production Planner fixtures and complete constrained outputs. Verify model-specific state and parity with fresh prefill.
- [ ] Identify compatible fixed prefix tokens after applying the actual chat template; save user-free checkpoints and metadata including model/runtime identity, configuration, token IDs and integrity information.
- [ ] Implement safe restore, position verification, suffix prefill and full-prefill fallback on mismatch, corruption or insufficient capacity. Handle cancellation and native cleanup before another call.
- [ ] Integrate the controller with Host dispatch and Resource Monitor snapshots/events. Add retention and eviction at safe boundaries, with accounting for active work, restore scratch and actual allocated capacity.
- [ ] Implement or instrument the feasible baseline policies and role-trace harness. Confirm what the runtime can physically release and report limitations where an arena cannot shrink.
- [ ] Add parity and failure-path tests and gather pilot measurements on the target phone before fixing evaluation budgets.
- [ ] After the LFM2 feasibility test, decide whether adaptive physical capacity selection is needed and feasible. If adopted, implement it and compare capacity changes, physical memory, restoration and transition overhead with fixed-capacity baselines.

## 5. Adaptive mobile–cloud task placement

### Question and comparisons

Does resource- and network-aware placement improve feasible, correct completion under changing conditions?

Compare local-only, cloud-only, static hybrid, feasible greedy placement and the proposed adaptive policy. Distinguish whole-turn cloud chat from task-level delegation, since their models, graphs and outputs may differ. Use at least one operation with genuinely compatible local and cloud implementations for matched placement comparisons; phone-side Weather alone still relies on a network provider.

### Workloads and measurements

- Exercise stable and constrained networks, connection loss during a remote task, normal and constrained device headroom, and single, independent-branch and dependent workflows.
- Record correct completion by deadline, useful partial results, task and end-to-end latency, peak mobile memory, transferred bytes, cloud calls, decision overhead, failed admissions, retries, duplicate work, and any permission or budget violations.
- Check status lookup, bounded retry, eligible local replacement, late-result rejection and explicit evidence gaps. Use a controlled cloud deployment and fixed data for the primary comparison; characterize live-provider runs separately.
- Present latency and completion rates by condition, plus a representative placement and recovery timeline.

### Required development

- [ ] Define and implement compatible mobile/cloud operation contracts, capabilities, evidence and provenance; prepare cross-language fixtures.
- [ ] Implement at least one cloud worker and task-level mobile bridge with authorization, identifiers, correlation, timeouts, idempotent submission and status recovery. See the cloud integration plan in the product-agrovision repository.
- [ ] Implement connectivity loss, retry and eligible local fallback without changing the authoritative turn owner; reject duplicate, late and superseded outcomes.
- [ ] Collect measured local and remote cost profiles. Add aggregate resource reservations and recheck feasibility, permissions, cancellation and deadlines before dispatch.
- [ ] Wire reproducible baseline policies and structured decision/outcome logs into the live or controlled workflow.

### Cloud system developments by evaluation stage

These tasks apply to product-agrovision. Recheck its branch and commit before implementation. The existing authenticated chat, whole-turn LangGraph workflow and Weather services provide starting points. The source review has not established a completed end-to-end mobile–cloud exchange. See the [cloud integration plan](../../../product-agrovision/docs/mobile-cloud-integration.md).

**Cloud-only baseline and recovery**

- [ ] Reuse authenticated session, message, history and terminal-response APIs for a text-only whole-turn baseline. Verify session ownership and capture end-to-end and server timings.
- [ ] Add a stable client turn ID, request fingerprint and durable owner/session-scoped status and result lookup. Reject conflicting reuse, serialize same-session admission, and handle engine completion before gateway terminal recording.
- [ ] Persist and expose approved public citations in terminal replies and history if evidence parity is evaluated. Keep internal audit and rejected drafts private.
- [ ] If evaluating cloud image requests, implement owner-scoped attachment references or equivalent ownership validation and consent handling.

**Hybrid task delegation and placement**

- [ ] Agree on versioned cross-language request, response and evidence contracts with shared positive and negative fixtures. Map mobile operations explicitly to engine worker types.
- [ ] Add authenticated, owner-scoped capability discovery, task submission and status endpoints. Persist requests before acknowledgement and implement atomic deduplication and conflicting-payload checks.
- [ ] Support durable dispatch and deadlines for work that may outlive a request or process. Provide best-effort cancellation if claimed. Test process restart, lost replies, concurrent submissions and unauthorized access.
- [ ] Implement a first read-only cloud operation, proposed as weather.forecast, using the engine's daily Open-Meteo data service. Normalize date, rainfall totals, temperature extrema, units, coverage, attribution, retrieval and issue times, and missing-data gaps. Keep precipitation probability distinct from rainfall amount.
- [ ] Add frozen-provider fixtures and gateway, queue, worker and response timings. Publish the operation after it matches mobile semantics. The phone retains Hybrid scheduling, revision acceptance and finalization.
- [ ] Add bounded typed adapters, uncertainty and evidence mapping for each additional evaluated worker. Add private expiring owner-scoped artifacts and sharing controls only if image delegation is evaluated.
- [ ] For Soil scenarios, agree whether the operation is a soil profile or forecast-dependent interpretation, then implement the selected contract and source mapping. Remote Weather establishes a delegation pilot; a local/cloud placement comparison needs semantically matched alternatives.

**Correction, quality and integrated evaluation**

- [ ] Echo task, attempt and request correlation and provide stable result lookup so the phone can reject duplicate or outdated results. Separately test Cloud-owned correction and whole-turn reconciliation.
- [ ] Provide frozen or versioned provider data, reference outputs, worker versions and evidence provenance. Record live-provider runs separately.
- [ ] Instrument queue, processing and provider latency, failures, retries and transferred bytes where available. Prepare a controlled cloud deployment.
- [ ] Add Dart/Python contract and integration tests for malformed inputs, expiry, lost replies, stale results, deduplication and evidence normalization. Apply required database migrations before enabling the feature.

## 6. Correction and selective re-execution

### Question and comparisons

Does selective replay preserve correct results while avoiding work after a correction? Compare full workflow replay with versioned dependency-based replay using identical corrected inputs and frozen external evidence.

Example: Disease image analysis is independent. Weather consumes a date, and Soil consumes Weather. After a date correction, Weather and Soil should rerun while the still-valid Disease result is retained.

Exercise single-task, downstream-chain, shared-input and no-affected-task corrections, plus corrections during in-flight work and repeated corrections. Measure affected-set correctness against an independent oracle, tasks and SLM calls rerun, correction-to-answer latency, late or stale commits, and agreement of facts, evidence and outcome with a fresh full replay. Report retries and failures separately. A table of rerun counts and a workflow timeline can present the results.

### Required development

- [ ] Connect user corrections and updated input versions to the existing revision and reverse-dependency APIs in the Assistant.
- [ ] Ensure affected descendants are invalidated and unaffected results are retained only when their inputs, evidence and permissions remain valid.
- [ ] Test in-flight cancellation or supersession, stale and duplicate completion rejection, retries and active Blackboard result replacement.
- [ ] Create a full-replay baseline, deterministic graph fixtures and a reference affected-set oracle. Freeze provider responses for equivalence testing.
- [ ] Add trace events for changed inputs, invalidated tasks, reruns, accepted results and correction completion.

## 7. Planner, specialists and answer quality

### Evaluation

Prepare a reviewed test set spanning single and multiple operations, independent and dependent tasks, paraphrases, missing inputs, unsupported requests and the languages the paper claims to support. Measure first-pass valid-plan rate, correct task selection, bindings and dependencies, appropriate clarification, timeouts and keyword fallback frequency. Syntactic validity does not establish semantic correctness.

Evaluate Pest and Disease only on supported labels and representative available images. Report dataset provenance, class support, macro performance where appropriate, uncertainty and abstentions. Include unsupported and low-quality inputs. Compare Weather outputs to frozen reference responses. Review a subset of end-to-end responses for evidence coverage, unsupported claims and appropriate limitations, ideally with qualified domain reviewers and an adjudication process. Restrict conclusions when representative data or reviewer coverage is limited.

### Required development and preparation

- [ ] Assemble and independently review labelled cases and expected operations, bindings, dependencies, clarifications and outcomes. Keep held-out cases separate from prompt and threshold tuning.
- [ ] Capture model proposals, validator outcomes and fallback reasons for consented or synthetic research cases without logging private user material.
- [ ] Provision the Pest bundle and validate the workflow on a phone. Integrate Disease into the shared workflow only if Disease results are claimed in the evaluated workflow; calibrate and validate its thresholds on appropriate data.
- [ ] Build or register any Soil/History operation used in the test workflows, with typed evidence and deterministic fixtures.
- [ ] Define scoring rubrics, supported classes, exclusion rules and reviewer procedure. Obtain native-speaker review before making language-quality claims.
- [ ] Verify forecast timestamps, missing-data handling and evidence attribution using frozen responses and separately on a live phone.

## 8. Integrated system and ablations

### Evaluation

Run a small set of complete scenarios combining local work, a compatible remote task, resource changes and a user correction. Compare a baseline using fixed cache management, greedy placement and full replay against the integrated configuration. Record the sequence of decisions, terminal outcome, latency, memory, remote calls and tasks rerun. Include a case where adaptation helps little or adds overhead.

To isolate effects, add ablations that enable individual mechanisms while holding the others fixed. A full factorial comparison is optional if resources permit. The separate mechanism experiments remain necessary to explain the results of the integrated comparison.

### Required development

- [ ] Complete the cache, compatible cloud delegation and correction paths described above.
- [ ] Assemble an end-to-end graph with real registered operations and a controlled remote worker; ensure feasibility and evidence contracts match across arms.
- [ ] Add a common scenario runner, policy configuration, trace correlation and automated outcome checking. Record failures, partial answers and retries.
- [ ] Verify execution on a physical device, then run the preregistered scenarios and preserve raw traces and scripts.

## 9. Priorities and recommended execution order

2. **Establish the experiment foundation.** Prepare a phone, profiling, paired trace runner, controlled evidence, reference cases and versioned builds.
3. **Validate LFM2 checkpoint feasibility.** Establish correct save/restore and physical memory behavior before implementing a full adaptive controller.
4. **Evaluate the core cache policies.** Add adaptive retention, baselines and pressure traces; run pilot experiments and freeze settings before held-out measurement.
5. **Complete correction handling and its full-replay comparison.** Verify affected-set and output equivalence before measuring savings.
6. **Integrate a matched mobile/cloud operation.** Add delegation, recovery and placement baselines, then evaluate network and device conditions.
7. **Evaluate Planner and end-to-end quality.** Review cases and report accuracy, abstentions, fallback and evidence gaps.
8. **Run the integrated study and ablations.** Repeat on a second physical phone if available and prepare the figures and reproducibility materials.

## 10. Suggested paper evaluation structure

1. Experimental setup, devices, models, workloads and measurement methods.
2. Baselines, evaluation metrics and statistical analysis.
3. Cache correctness, memory–latency trade-offs, restore overhead and energy when available.
4. Placement performance under resource and network changes.
5. Correction correctness and selective replay savings.
6. Planner, specialist and final-answer quality.
7. Integrated workflow and ablation results.
8. Limitations, device and dataset coverage, failed cases and reproducibility.

No results should be inferred from the proposed methodology. Describe the actual implementation, baselines and outcomes that were measured, including cases where a technique offers no improvement.
