# Resource policies and inference state

The greedy placement score and numerical defaults below are pilot candidates. The [mode and placement guide](../../packages/croptimum_orchestration/lib/src/placement/README.md) describes constrained lookahead. The KV section follows the [adaptive loading decision](../decisions/0002-adaptive-role-kv-loading.md). The [local AI guide](../../packages/croptimum_local_ai/README.md) covers host integration.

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

The controller loads the fixed prompt checkpoint of a role when that role actually executes locally. It dynamically decides how many completed roles' checkpoints to keep in RAM. This can range from zero inactive checkpoints under pressure to several when the phone has headroom. The model weights remain resident under the host's chat and turn lifecycle.

### Static checkpoint lifecycle

1. **Build once per compatible configuration.** Identify the stable, user-free prefix for each actual SLM role. Place inputs that can change per invocation after the checkpoint boundary. Prefill the fixed prefix and publish its state atomically as a versioned, checksummed file in private app storage. Build during qualified provisioning or at the first eligible call, subject to storage and peak memory admission. Rebuild if the identity changes or the file is corrupt.
2. **Choose a path when the role is dispatched.** After validation, reuse a matching resident prefix if it fits. Otherwise compare disk restore plus remaining prefill with full prefill using measured costs and the current budget. Include verification, read and deserialization time, and temporary allocations. Use full prefill if restore is unavailable, slower under the active cost policy, or cannot fit. If neither path fits, report infeasibility to the executor.
3. **Keep or release after execution.** Pin the live sequence through inference and cleanup. At a safe boundary a supported backend may keep only the verified static prefix as an inactive entry. Release its native handle or slot when it falls outside the allowance. Its existing disk file stays available, so releasing a resident copy requires no new disk write. Reset or release the sequence if the backend cannot safely separate its variable suffix.

Limit the first implementation to loading at actual dispatch and retaining prefixes already used. Speculative preloading and persistence of user-specific KV are outside this policy. The Transcript and Blackboard hold workflow data separately. KV stays on the phone.

### Adaptive residency and admission

Reconsider residency before a local inference starts, after it completes, and on material memory or thermal changes. Read the latest Resource Monitor snapshot and the executor's reservation ledger. Reserve space for mandatory work first, including the active context and its growth, scratch memory, any concurrent allocation, and staging for the selected restore path. Reuse fresh observations and coalesce routine changes. A pressure event can reduce the inactive allowance to zero.

Rank eligible inactive prefixes by expected avoided work per additional unit of capacity. For the first policy, use a short-horizon estimate of the next local SLM use and measured per-role costs.

```text
saving = max(0, best feasible nonresident cost - resident reuse cost)
priority = estimated probability of near-term use × saving / max(1, marginal bytes)
```

Start with latency as the cost. Include phone energy once it can be estimated consistently for both paths. Use pending graph roles for known upcoming calls and recent role use for follow-up estimates. An unstarted remote or deterministic operation creates no demand for local KV. A new free-text turn may call the Planner, while a structured correction may bypass it. Calibrate the prediction horizon and estimates on development runs. Use a stable tie-break, such as nearest known use and then role ID. If safe headroom or relative costs are unknown, use the qualified on-demand path until the pilot supplies those estimates.

Keep the highest-value entries that fit the remaining allowance and release the rest. Account for shared capacity once. Distinguish physical bytes from occupied slots when the backend uses a preallocated arena. The executor's current memory readings already include resident allocations, so charge additional bytes only when they are absent from the reading. Credit memory reclaimed by eviction only after the allocator can provide it. Dropping an inactive slot inside a fixed arena may free capacity for inference while the app footprint stays the same. Record what the controller kept or released, the chosen inference path, the estimated and observed costs, and the reason for each action without logging prompt content.

### Compatibility and fallback

Render and tokenize the actual prompt, including template and role markers. Match exact token IDs through the supported boundary and verify the model, quantization, adapter, tokenizer, template and catalog versions, runtime and backend format, KV layout, mask and positions. A hash locates a candidate. Verify the candidate before reuse. If a boundary or runtime configuration differs, use an earlier verified checkpoint where supported or full prefill. Rebuild the final token's logits if required by the backend. Initialize decoding state for each request.

On failed restore, drop the unusable handle, clear partial state, and recheck whether full prefill fits. For example, a crop edit can preserve a committed forecast while changing earlier synthesis tokens. The executor can still pass the forecast to synthesis. The host must verify the newly rendered prompt before reusing any KV. Predicting how much of an edited session prefix survives is a separate extension.

**Runtime gate.** Probe a pinned [llama.cpp sequence-state implementation](https://github.com/ggml-org/llama.cpp/blob/master/include/llama.h) for save/load, compatible positions, truncation, cancellation, corrupt-file behavior, physical reclamation and output parity on the actual phone. If erasing merely frees slots, report that separately. A fixed pool cannot substantiate a peak-RAM reduction from slot reuse alone. Test smaller arenas or context teardown as distinct interventions.
