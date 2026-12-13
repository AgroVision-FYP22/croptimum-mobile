# Resource policies and inference state

**Earlier proposal.** The greedy placement score and numerical defaults below are reference candidates. The [mode and placement guide](../../packages/croptimum_orchestration/lib/src/placement/README.md) describes constrained lookahead from the subsequent edge-cloud methodology. The [local AI guide](../../packages/croptimum_local_ai/README.md) covers inference and KV cache ownership.

The policies use the same immutable observation and budget snapshot. The monitor owns observations. An admission ledger inside the Executor owns reservations. Placement owns the site decision. Only the Local SLM Host owns native memory and applies KV decisions. Keep all three research mechanisms independently switchable.

## Observation and admission

`ResourceSnapshot={seq,at,availableBytes,lowMemory,thresholdBytes,appBytes,freeStorageBytes,batteryPct,charging,thermal,cpuLoad,networkId,validated,metered,rttMs,upBps,downBps,recentFailures,capabilityGeneration}`. Every observation can be unknown and carries a sample time. Use callbacks and sample on foreground, dispatch, task completion, resource pressure and revision. Pilot polling cap is once per five seconds while active, stopped in background. High-rate experimental profiling is separate.

| Adapter | Signal and response in the pilot |
|---|---|
| [Android MemoryInfo](https://developer.android.com/reference/android/app/ActivityManager.MemoryInfo), process measurements and native allocation ledger | Treat available memory as an estimate. Low-memory signal or missing safe headroom stops speculative allocation. Evict unpinned state, resample and retry admission. |
| [PowerManager](https://developer.android.com/reference/android/os/PowerManager), battery state, storage and runtime timings | At severe thermal status block new heavy local work. At critical cancel heavy work at a safe boundary. Resume after two non-severe samples five seconds apart. Below 20% unplugged favor measured energy until charging or above 25%. Disable persistent writes when staging would leave less than 100 MiB free. |
| [ConnectivityManager callbacks](https://developer.android.com/develop/connectivity/network-ops/reading-network-state) and permitted gateway traffic | Track reachability separately from connectivity. Reset estimates on network change. Update RTT, throughput and failure rate with EWMA gain 0.25. After two consecutive failures cool down 15 s. Re-enter on a successful allowed probe or request. Strict mobile sends no probes. |

Stale samples over 15 s require refresh before a heavy decision. Unknown CPU/thermal signals disable speculative work. Missing energy calibration removes that term and its weight, logged explicitly. Missing network rates use conservative calibration buckets for the current network or disable large uploads. On platforms without a qualified memory profile allow only lightweight verified paths. Never interpret missing values as zero cost.

Use a calibrated whole-app budget `B` per device. For a new allocation use bytes consistently.

```text
extra = max(0, min(B - currentAppBytes,
                   availableBytes - thresholdBytes) - guard - outstanding)
admit if peakAdditionalBytes <= extra
```

`guard` starts at 64 MiB. `outstanding` counts granted allocations still absent from measurements. Include UI, weights, fixed KV arena, image decode, tool buffers, active sequence growth, generated tokens, workspace and transient restore copies exactly once. Reserve expected growth before opening a context. Incremental charges use profiled high-water marks, never raw tensor size alone. A fixed allocation already charged to the app also needs a **logical** slot check. Do not credit a proposed eviction as freed physical memory until observed. Atomically grant or refuse leases. If infeasible, shed optional work, choose a qualified smaller context or permitted remote task, wait or abstain.

## Mode and placement

1. Resolve before planning from user preference, allowed data classes, known request requirements, installed capabilities, server session continuity, consent, connectivity and local feasibility. Mobile permits local only. Cloud sends the entire turn through existing chat. Hybrid requires local coordination, draft and Judge capability, and permits delegated specialists. A Hybrid turn may end up fully local.
2. Honor a feasible preference. If infeasible, offer permitted modes ordered by least disclosure and feasibility. Only pre-authorized automatic fallback may choose one without asking. Strict offline and denied data categories are hard constraints. No preference defaults to Mobile for feasible work. Otherwise request consent. After the plan is known, an infeasible task within the chosen mode yields a gap or request for a new turn. Never switch coordinators mid-turn.
3. On every readiness or retry event filter by role and input contract, consent, pack/model and evidence coverage, quality floor for the workload, session scope, reachability, metering, cloud quota, bytes, memory lease feasibility and remaining deadline including downstream mandatory work. Allow only read-only delegated operations. Enforce local-only capability injection in airplane mode.
4. Estimate local finish time from queue, load, cheaper feasible KV path, tools and decode. Remote time includes queue, upload and download bits divided by measured rates, network round trip and service time. Include retry risk, radio energy and waiting. Derive bucketed estimates on development traces by operation, input size, site and device. Use a read-only KV estimate. A site choice never reserves or restores state by itself.

For each feasible pair use the following reproducible pilot score. Lower is better. Normalize by the same positive per-operation reference times, energies and transfer budgets frozen across sites before a run. Clip each ratio to [0,2]. Use measured request failure frequency for `pFail` with a smoothed development prior.

```text
cost = 0.50*timeRatio + 0.25*energyRatio + 0.10*transferRatio + 0.15*pFail
```

In battery-saving mode shift 0.15 from time to energy when calibrated. Renormalize over available terms. Prefer the previous feasible site for this operation within 10% of minimum cost for up to 30 s. Otherwise choose minimum cost with the [registry tie-break](../contracts/runtime.md). Hard failures override hysteresis immediately. Log all rejected sites, estimates, units, selected action and actual outcome. In-flight work finishes where started unless cancelled, fenced or timed out. A new attempt re-enters placement.

**Separate experiment.** Under unstable connectivity, prioritize among otherwise ready remote tasks by the number of mandatory local descendants whose last missing remote input this task supplies, divided by predicted remote seconds. Use this only within equal deadline priority and never starve a tighter deadline. Compare against deadline ordering and reactive fallback. If the workload has no competing remote tasks or downstream local dependencies, this experiment cannot support an offline-readiness claim.

## KV Cache Controller

**Hard validity before cost.** A semantic artifact can remain usable when a corresponding transformer suffix cannot. Render and tokenize the actual new prompt. Match the model weights and quantization, adapter, tokenizer and special tokens, template, role prefix, runtime build and state format, backend, KV precision/layout, context and positional settings, attention mask and token positions. Partition private state by account and session. Compare exact token IDs through the proposed boundary. A digest only locates candidates. Use the longest *supported and verified* matching checkpoint at or before the first difference. No arbitrary suffix reuse.

For `[system | tomato | forecast] → [system | capsicum | forecast]`, the forecast artifact can remain valid while the synthesis KV after the first changed token is discarded. Retokenize the full rendered prompt because a boundary can change tokenization. If the runtime cannot safely trim, use a shorter saved checkpoint or cold prefill. Rebuild the final prompt token when needed for next-token logits. Never assume that restoring state restores sampler state. Use fresh deterministic decoding settings for controlled comparisons.

| Class | Creation, residency and disposal |
|---|---|
| Static role prefix | Build once on device after installation for actual SLM roles only. Save versioned, checksummed, user-free files atomically in private storage when supported and useful. Rebuild on identity changes or corruption. Skip static persistence if unavailable. |
| Active context | Pin the single running sequence. At safe task boundaries admit eligible inactive checkpoints subject to logical slots and physical leases. Never evict a live generation. |
| Prior answer or revision | RAM only, same account and session. Allow exact compatible prefix reuse across edits. Drop affected suffixes immediately. Clear on account lock, deletion, expiry, pressure or process death. Keep transcript and evidence independently. |

### Reproducible candidate algorithm

Re-evaluate at task completion, upcoming role selection, edit, expiry, pressure and foreground return. Use measured cost tables by device, thermal bucket, prefix length, storage warmth and runtime. `C(action)` combines normalized latency, energy and persistent writes with pilot weights 0.55, 0.35 and 0.10. Shift 0.20 from time to energy under low battery if calibrated. Match normalization references across actions. Use feasible actions only.

1. Check compatibility, remove expired candidates, reserve active growth and scratch. For a demanded prefix compare warm continuation, restore plus remaining prefill and full prefill. Include staging peak, verification, deserialization and any suffix rebuild. Use the cheapest measured feasible path. Default to cold prefill for unqualified restore.
2. For each inactive checkpoint `i` estimate next-use probability within 120 s from role transitions, pending graph nodes and recent edit categories. Partition outcomes `e` into unchanged follow-up, edit by input kind, retry and no reuse. Use development counts with one pseudo-count per category. Do not consume future test events. For each outcome estimate the distribution of compatible checkpoint lengths `L` from observed token boundaries, not graph distance alone.
3. Compute a marginal benefit against the best feasible path without that checkpoint.

```text
gain(i) = Σ_e P(e | observed state) × E_L[
            C(best without i, e, L) - C(best with i, e, L)]
          - C(keep i)
priority(i) = gain(i) / max(1, marginal resident bytes)
```

For no reuse the difference is zero. Charge keep overhead including measured maintenance costs. Count shared pages once. Recompute marginal benefits after each admission so overlapping checkpoints cannot claim the same saving twice. Use logical occupied bytes for a fixed pool, and label that distinction in traces.

4. Greedily admit positive benefits in descending priority until neither byte nor slot constraints permit another entry. Break ties by nearer known use then stable ID. Replace an incumbent only for >10% higher priority except on expiry, invalidity or pressure. No speculative prefetch or dynamic disk serialization in v1. Eviction drops RAM handles while a valid static file may remain.
5. For eligible dynamic state choose TTL in seconds as `round(120 × pReuse × headroom)`, capped at 120. `headroom` is the remaining fraction of the inactive cache allowance before selection, in [0,1], zero under pressure or no allowance. A zero TTL discards immediately. Expiry runs from last actual use. Never extend on inspection. TTL cannot make stale state valid.
6. Update per-action measurements and log decision overhead. During held-out comparisons freeze probability tables and calibration or explicitly run a separately declared online-learning condition. A native restore error discards the handle, clears contaminated context and falls back to prefill once if feasible. Never send KV to cloud.

**Runtime gate.** Probe a pinned [llama.cpp sequence-state implementation](https://github.com/ggml-org/llama.cpp/blob/master/include/llama.h) for save/load, compatible positions, truncation, cancellation, corrupt-file behavior, physical reclamation and output parity on the actual phone. If erasing merely frees slots, report that separately. A fixed pool cannot substantiate a peak-RAM reduction from slot reuse alone. Test smaller arenas or context teardown as distinct interventions.
