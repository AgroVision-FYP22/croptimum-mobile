# Evaluation protocol for the integrated journal study

**Status** — design for a pilot. No measured benefits, novelty finding, guaranteed memory target or publication outcome. The candidate algorithms are in [resource policies](../architecture/policies.md). Freeze estimators, thresholds and analysis after a separate development pilot and before evaluating held-out cases.

## Questions and comparisons

| Question | Controlled comparison | Primary endpoint and guardrails |
|---|---|---|
| RQ1. How do adaptive loading and retention trade memory for latency? | Compare adaptive residency, fixed on-demand restore, all-resident checkpoints where feasible, and full prefill. Use the same model residency rule in every arm. | Peak whole-app PSS, time to first token, end-to-end latency, joules per correct completion, and output validity |
| RQ2. Which resource and workflow signals improve retention decisions? | Compare adaptive residency with a fixed inactive allowance and a recency policy at matched capacity. Remove the next-role signal in a separate ablation. | Physical memory and logical occupancy, restore frequency by role, resource limit breaches, and decision overhead |
| RQ3. Does adaptive placement help under connectivity and resource changes? | Mobile-only, Cloud-only, static hybrid, fastest feasible, budget/quality-aware greedy, reactive fallback and adaptive placement. Hold cache and revision policy fixed. | Correct completion by deadline, useful partial coverage, blocked time, transferred bytes, cloud use, energy and latency |
| RQ4. Can a correction preserve independent work without changing the judged outcome? | Full replay vs planned descendant replay vs actual versioned reads, with cold and compatible KV conditions. | Exact affected-set precision/recall, stale acceptance, unnecessary task reruns, correction latency, fact and citation equivalence |
| RQ5. Do effects generalize? | Cross the mechanisms on the common supported subset, report per-device, language, modality and network interactions. | Correct completion, quality, peak PSS, energy and latency with paired uncertainty |

## Primary cache comparison

| Arm | Behavior |
|---|---|
| **Adaptive loading and retention** | Choose a compatible resident prefix, disk restore, or full prefill when the local role runs. Keep inactive prefixes according to current headroom, likely next local use, and avoided cost. |
| **Fixed on-demand restore** | Keep the same eligible checkpoint files on disk and release each inactive prefix after its call. Use the same restore-versus-prefill rule on a miss as the adaptive arm. |
| **All-resident** | Keep all eligible fixed role checkpoints in RAM alongside one active sequence if the device and runtime can support it. Report infeasible conditions explicitly. |
| **Full prefill** | Run ordinary decoding with no cross-call prefix reuse. |

Keep weights, phone, build, context settings where feasible, prompts, decoding, executed roles, and compatibility checks matched. Compare adaptive residency against all-resident for peak app memory. Compare it against fixed on-demand restore for latency, restore frequency, and memory use. Full prefill separates the value of saved prefixes from the benefit of adapting residency. Measure checkpoint construction and persistent writes as setup costs. Include any initial loading of resident checkpoints in session measurements and also report steady-state runs.

Exercise abundant headroom, room for one inactive prefix, and pressure that leaves no room for inactive prefixes. Include workflows with multiple actual local SLM roles, repeated Planner calls, optional synthesis or Judge calls that bypass inference, and waits for remote work. Record distinct roles loaded and retained, physical memory, occupied slots, staging peaks, restored bytes, time to first token, prompt and output tokens, controller time, energy, and result validity. Use natural call frequencies for principal results and label repeated-prompt and induced-pressure stress tests.

**Attribution.** In a controlled hybrid harness use the same worker semantics, assets, outputs and delays across policies. Replay fixed traces for algorithm isolation, then execute real workers on phones. For a joint ablation cross adaptive vs fixed placement, adaptive residency vs fixed on-demand restore, and selective vs full replay (eight cells). Report production cloud chat separately where graph, model, Judge or evidence differs. Corrections can change which roles run. Edit-specific prefix prediction is a separate extension and stays outside the primary cache comparison.

## First feasibility experiment

1. Instrument one physical Android phone with a pinned native build and one shared model. Record hardware, OS, app and library commits, ABI, thread count, backend, context length, KV precision, model and prompt hashes. Test actual Planner and Synthesizer prompts and optional semantic Judge separately. A deterministic role has no system-prefix cache to optimize.
2. Measure idle app, loaded weights, allocated empty context, populated context, serialized checkpoint, warm and cold restore, sequence erase, context destruction and repeated turns. Test 128, 512 and 1,024 prefix tokens where feasible. Record real memory and temporary allocations at each step. Compare to analytical tensor size only as a cross-check.
3. Run sequences that alternate and repeat Planner and Synthesizer calls. Change available headroom between calls and verify which checkpoints remain resident and which are restored only at dispatch. Test a mismatched prompt boundary, a corrupt file, and cancellation followed by a clean call. Compare outputs with fresh prefill. Use the [two-branch fixture](../contracts/leaf-rain.json) for correction and late-result tests with frozen evidence.
4. **Go/no-go.** Require zero incompatible hits, stale commits and duplicate final answers. Require reproducible physical memory variation with checkpoint residency or a meaningful measured restore/prefill trade-off before expanding the KV experiment. If fixed arenas dominate, separate allocation sizing from reuse and report slot capacity as its own outcome. If the calls rarely reuse a role prefix or restore brings little benefit, record that result and reassess the policy.

## Measurement design

- **Devices.** Provision at least one low-, mid- and high-capability physical Android phone as available. Suggested strata are ≤4, 6–8 and ≥12 GB installed RAM, with SoC, bandwidth, storage, thermal behavior, OS and acceleration recorded separately. Use one model per device at a time. A single handset per tier supports device-specific conclusions only. Profile at native capacity and under a common feasible cap. Separately test the earlier whole-app target of less than 1,000,000,000 bytes. Keep infeasible cells and failures in results.
- **Workloads.** Pilot with 60 distinct cases split across single-role, independent branches, dependent soil/forecast, visual diagnosis, dated/offline evidence, and human corrections. Include English, Sinhala, Tamil and code-switching. Label expected tasks, acceptable outcomes, missing-data behavior and actual read dependencies independently of the policy. Add repeated follow-ups and contested facts. Split by conversation, field, crop, source photo and near-duplicate group. Isolate training, calibration, pilot and final test cases. Sixty pilot cases cannot validate all classes or languages.
- **Connectivity.** Replay versioned traces for offline, stable, bandwidth-limited, intermittent and prolonged loss. Inject failure before send, during upload, after completion before receipt and during revision. Block egress in Mobile tests. Repeat with normal and pressured memory, charging and unplugged states, controlled thermal bands and slow storage. Control screen brightness, background load, initial temperature and cooldown. Record actual conditions, including interventions that failed to reproduce.
- **Runs.** Randomize balanced policy order within device and case. Separate cold launches and warm sessions. Begin with two warm-ups and five measured paired repetitions per pilot condition. Estimate final independent-case count and repeat count from pilot variance and a preregistered minimum effect. Avoid treating repeated runs on one case as independent samples.
- **Memory and energy.** Sample aggregate process PSS at a pilot interval of 1 s, RSS at 100 ms and native high-water marks at allocation boundaries, including staging and vision. Record missed short peaks and profiling overhead against uninstrumented runs. Never sum nonconcurrent per-process peaks. Prefer an external power meter, otherwise calibrate available device counters against a reference. Integrate power over a defined start-to-terminal interval, report gross and idle-adjusted joules separately. Battery percentage alone cannot measure task energy. Report phone-side energy separately from any measured server cost.
- **Analysis.** Report paired absolute and relative differences, median and p95 latency, per-device plots, failure rates, effect sizes and 95% cluster-bootstrap intervals resampling independent conversations within device. Report energy per success as total joules including failed attempts divided by correct completions, undefined if none. Count timeouts, abstentions, failures and unsupported workloads separately. Use both all-submitted and prespecified feasible denominators. Never count an incomplete recommendation as a completed answer.

## Trace and metric definitions

Each opt-in trace carries pseudonymous run, device, case, turn, revision, task, invocation and attempt IDs, relative monotonic timestamps, configuration hashes, dependency versions, evidence age, mode, sites considered, policy action and reason, deadlines, pressure, thermal and network samples, prediction and actual timings, SLM calls, tokens, bytes, energy method, final status and reference score. Keep user text, images, exact location, credentials and KV bytes out of research logs. Publish synthetic fixtures or consented, appropriately licensed data only.

| Metric | Definition |
|---|---|
| End-to-end / correction time | Submit or confirm edit until committed terminal UI event, including queues, waits, retries and finalization. Time each task, tool, prefill, decode, transfer, restore and controller separately. |
| KV hits | Calls reusing at least one verified token / eligible inference calls. Also sum reused tokens / total prompt tokens, split RAM and disk, static and dynamic. Record attempted invalid hits rejected and exact compatible lengths. |
| Re-execution saved | 1 − executed specialist invocations after edit / specialist invocations for matched full replay. Include retry counts separately. Verify against an independent dependency oracle. |
| Grounding and quality | Objective correctness, macro-F1 for supported classes, reliability curves, calibration error, selective risk vs coverage, retrieval Recall@5 and normalized discounted cumulative gain, evidence coverage, unsupported claims, correct abstention and judged workflow success. |
| Resilience | Correct completions within deadline, fraction of prespecified useful subgoals met, time blocked, bytes and requests per site, lost replies reconciled and duplicate commits. Score partial usefulness separately. |

## Selection and release gates

These are proposed pilot thresholds to ratify before held-out testing. They are deliberately separate from architectural invariants.

- **Correctness invariants.** All malformed semantic plans blocked before dispatch, no outbound calls in Mobile, no stale or cross-account acceptance, no unjudged drafts, exactly one terminal record per completed revision. Require replay equivalence of structured facts, evidence identities, dates and verdict on deterministic frozen fixtures. For numerical backend variation preregister a tolerance using repeated cold controls and reject any decision-changing difference.
- **Model choice.** Select the smallest fitting configuration that clears task and language gates. Measure first-pass valid plans separately from semantic task correctness and fallback rate. Pilot targets are ≥95% valid first proposals and ≥90% correct task graphs per supported language. If unmet, narrow supported intents or compare a stronger model. Require independent blinded review by two domain reviewers with adjudication for disagreements on factuality, applicability, evidence and uncertainty.
- **Vision and retrieval.** Enable a class only with independent field examples and a prespecified precision/coverage interval. Pilot targets are ≥90% accepted-case precision and ≥70% coverage per enabled class, plus a separate unknown-class challenge. Quantization must preserve gates. Start lexical retrieval at ≥90% Recall@5 per evaluated language. If it misses, inspect term and tokenizer errors before testing embeddings. Admit semantic retrieval or a VLM only with a reproducible quality gain and disclosed resource cost under the same budget.
- **Research decision.** Before held-out runs, use the pilot to set a meaningful peak PSS reduction relative to all-resident and a meaningful latency reduction relative to fixed on-demand restore. Declare the acceptable memory, quality, and energy costs for each comparison and report uncertainty. Report infeasible all-resident cells separately from paired estimates. For placement, the proposed target is at least five percentage points more correct on-time outcomes under interruption relative to reactive fallback at matched limits.
- **Novelty.** Independently verify primary methods and code for the report's closest persistent-cache, workflow, TTL, mobile swapping and placement references before framing novelty. Record which signals, assumptions or actions differ and which experiment isolates the difference. A new name or integration alone cannot establish a new algorithm.

## Build and test sequence

| Increment | Acceptance evidence |
|---|---|
| 1. Contracts, fake clock and in-memory executor | Golden and negative fixtures, duplicate keys, cycles, unknown workers, incompatible ports, impossible deadlines, two completions in either order, single finalization |
| 2. SQLite and corrections | Crash before/after commit, duplicate replay, migration rollback, disk full, invalidated in-flight task, optional skip, Judge repair exhaustion, user edit vs full replay |
| 3. Cache policy and physical runtime probe | Fake resource changes and next-role events, then compare prefill and restore on Android. Verify multiple inactive entries where supported, corrupt snapshots, wrong models, cancellation, and physical reclamation versus slot reuse |
| 4. Offline app and evidence | Provision, cold-start in airplane mode, complete a sourced field query, kill/reopen, correct it, inspect citations. Include stale packs, unsupported classes and missing models |
| 5. Hybrid bridge | Contract fixtures shared with the backend, duplicate/lost replies, auth expiry, denied uploads, late success after local fallback, outbox conflicts and socket progress |
| 6. Integrated study | Frozen manifests, paired baselines, ablations, documented exclusions and failures, reproducible traces, analysis scripts and reviewed domain labels |

Reuse the cloud tests under `agentic-engine/tests/graph/`, `agentic-engine/tests/grounding/` and `backend/tests/api/test_chat_routes.py` as behavioral references. Keep deterministic package tests independent of live networks and models. Run real service and physical-device experiments separately.
