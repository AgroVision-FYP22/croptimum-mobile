# Execution mode and placement

This guide adapts the 12 December 2026 *Croptimum Edge-Cloud Orchestration Methodology*, especially A3–A6 and B1–B6, to the mobile architecture. Mode resolution and placement are deterministic decision functions. The app calls the Mode Resolver before handing a turn to either coordinator. For phone-owned turns the [Workflow Executor](../workflow_executor/README.md) supplies task context to Placement Policy and applies its recommendations.

## Resolve the mode before planning

Build a cheap request profile from explicit app intent, attachments, known field or crop context, installed local capabilities and runtime observations. Free-text hints may inform preflight estimates. Treat inferred coverage and live-data needs as provisional until the task graph is validated. A phone-owned free-text turn uses one local planning call. Structured app actions can supply their intent directly.

| Mode | Preflight feasibility and ownership |
|---|---|
| Mobile | The phone can coordinate and plan or construct a structured action. Check likely local coverage and any known fresh-data requirement. The phone owns the turn and all tasks remain local. |
| Hybrid | The phone can coordinate and plan, and the gateway is reachable for authorized delegation. The phone owns the turn. Local and compatible cloud implementations are eligible within user policy. |
| Cloud | The gateway can accept the authorized whole-turn request within connectivity and sharing limits. The cloud owns the turn and coordinates its own tasks. |

Honor a feasible fixed preference. If it is infeasible, consider the user's fallback order. For an opted-in Auto setting, the methodology proposes Hybrid when phone coordination fits the resource budget, then Cloud, then Mobile where feasible. Account for the cost of local planning even if Hybrid delegates every specialist task.

If the device cannot plan or coordinate a Hybrid turn, the Mode Resolver can select Cloud before the turn starts, provided the Cloud Gateway is reachable and the user's existing settings permit the whole-turn Cloud request. This fallback requires no additional consent prompt. Apply the existing consent rules for other fallbacks. If no mode is feasible, return a reason and capability warnings so the app can explain the gap or offer to wait.

Keep the resolved mode and coordinator fixed for the turn. In Mobile mode, a request for remote escalation can offer a new Hybrid turn with consent. Preserve the current Mobile turn's local-only boundary.

## Place tasks within a phone-owned turn

The proposed research policy is **constrained lookahead**. It evaluates assignments for the remaining unstarted graph and proposes work for the ready set. Pending assignments are estimates that can change at the next decision. Running work contributes its remaining lane occupancy and reserved costs. Completed work contributes sunk costs and committed inputs.

1. **Build a decision snapshot.** Use the Dependency Engine's read-only graph and ready set, compatible Registry options, current mode and permissions, timestamped resource observations, evidence freshness, device and network profiles, and remaining budgets. Read KV warmth as a cost estimate through the local AI host. Include required synthesis and Judge work when reserving capacity and estimating the remaining critical path.
2. **Gate candidates.** Check permission, input and output compatibility, model or pack coverage, local memory and runtime capacity, battery and thermal conditions, gateway reachability, payload redaction, evidence freshness and the applicable quality floor. An unavailable or stale forecast is a blocked input unless the operation explicitly accepts a dated snapshot as qualified evidence. Preserve privacy, mode, physical admission and critical quality requirements throughout search and recovery.
3. **Estimate and search.** Use per-implementation mean latency, energy and metered bytes plus separately calibrated conservative values for budget and deadline checks. Estimate quality from labeled operation and implementation profiles. Local costs include model load or switch, reusable prefix, prefill, decode and tools. Remote costs include queue and service time, round trip, upload, download and phone radio energy. Simulate a dependency-aware schedule with finite execution lanes and shared memory constraints. Minimize normalized turn completion time plus criticality-weighted quality loss under energy, metered-data, deadline and quality limits.
4. **Return a bounded recommendation.** Use branch-and-bound as the methodology's starting algorithm for small validated graphs. Prune on conservative resource totals and a valid lower bound on time and quality loss. Use a stable tie-break such as lower data, fewer model switches, then local. If the search reaches its time cap, use a feasible incumbent or a deterministic greedy fallback that applies the same mandatory constraints. Only ready recommendations can be dispatched. Keep a prior tentative plan to reduce churn only when the resulting whole assignment still passes the gates and budgets.

Use a Budget Manager or equivalent to account for planning, running work, retries, potential escalation and finalization. The proposed virtual queues tighten later allowances based on past energy and metered-data use. Profile or calibrate allowance maps, estimates, quality thresholds and timing limits on target phones. Estimates guide admission and must be checked against actual consumption during evaluation.

## Reconsideration and degraded service

Reconsider on plan acceptance, task outcomes and newly ready work, meaningful device or link changes, and bounded Judge revisions. A revision for stale evidence requires a source that satisfies freshness. A revision for insufficient capability can tighten the operation's quality requirement if the task contract supports it. Coalesce noisy observations. Hard changes such as link loss or memory pressure must affect admission promptly. A task with no compatible option remains in the graph with a reason. Independent work may continue. The [Dependency Engine](../dependency_engine/README.md) tracks which consumers still need a result.

If no assignment fits the current targets, the methodology suggests trying data, energy, deadline and non-critical quality in that order. Relax only targets that the active settings allow to change. Honor strict user and platform limits, including data saver where it imposes a cap. Record each concession. If the workflow still cannot continue, wait within its deadline, ask for input or pass an explicit limitation through synthesis and judging.

For eligible Hybrid tasks, evaluate **local-first escalation**. Compare a calibrated local quality signal with the operation-specific acceptance threshold. Where authorization, connectivity and the remaining budget permit, try one cloud implementation. Account for the expected extra call and reserve its resources before dispatch. The runtime can retain the local finding as qualified evidence. A raw classifier score alone cannot justify escalation or acceptance.

The policy returns recommendations, tentative assignments, blocked reasons and an explanation of the binding constraints. The Executor owns logging, task attempts and state changes. Keep profiles, budget accounting and diagnostic storage outside the pure decision function. Compare the policy with simpler controls using [the placement evaluation guide](../../../../../docs/research/edge-cloud-placement.md).

## Status

Implemented: the Mode Resolver; the placement types, shared configuration and feasibility gates; the options builder over the Agent Registry; the baseline policies `AlwaysLocal`, `AlwaysCloud` and `StaticRules`; and decision and outcome logging. Planned: cost estimates and the profile store (M12), constrained lookahead search with relaxation and plan inertia (M13), the budget manager (M14) and quality escalation (M19). Until M12 every option's estimate is unknown, so the baselines choose by rule only.

### Configuration

`config/placement_config.v1.json` holds the limits, the per-operation criticality, quality floor, sensitive inputs and freshness, and the Static Rules battery level. The app passes its text to `PlacementConfig.parse`. `PlacementConfig.modeConfig` builds the Mode Resolver's `ModeConfig` from the same file, so the resolver, the request-profile builder and placement share one source. The quality floors and criticalities are placeholders to be tuned (methodology A8.3); no code reads the quality floors yet. `PlacementOptionsBuilder` checks at construction that the file has an entry for every operation in the registry, and throws otherwise, so build it after the registry is sealed.

### Gates

Each gate is a pure function in `Gates` that returns null or a `GateRejection`. `Gates.firstRejection` runs them in this order and stops at the first failure: `mode_forbids`, readiness, then for a local option `memory`, `thermal`, `battery_critical` and `stale_evidence`, or for a cloud option `gateway_not_configured`, the link gates and `privacy`. A reading a gate needs but the snapshot lacks never passes. The exceptions follow the methodology: an unknown peak memory does not reject by itself, and unknown free memory rejects only model lanes (`slm`, `vision`). An unknown evidence age passes only for an operation that allows flagged cached data. The RTT and failure-rate limits apply to a degraded link as well as an up one; a degraded link must also have room before the deadline for the option's p90 latency.

The Registry's availability `reason` is free text. The readiness gate reads two reserved values: whoever marks a local implementation not ready because its model or pack is not installed must use `model_missing` or `pack_missing` (`Gates.reasonModelMissing`, `Gates.reasonPackMissing`). Any other reason gives `not_ready` with the reason as its detail.

### Baseline policies

A baseline returns its options in order of preference, and the first one that passes the gates wins. Only tasks in the graph's ready set are committed; other remaining tasks get a tentative choice; a task with no feasible option is blocked, with the rejections of its options. A task that depends on a blocked task is not marked blocked here, because the Dependency Engine tracks that. `bindingConstraint` is `gate:<code>` when a gate removed the policy's first choice, `mode_mobile` when the Mobile turn removed a cloud first choice, `no_options` when a task has no registered implementation, and `policy_rule` otherwise. A local option that answers from cached evidence not known to be fresh adds `cached_evidence:<taskId>` to the plan's `relaxedConstraints`, and the log's `relaxed` list.

### Logging

The Executor creates one `PlacementTelemetry` per run and calls `recordMode` when the mode is resolved and `recordOutcome` when an attempt ends. It holds its policy as a `RecordingPlacementPolicy`, so every `plan` call writes exactly one `placement_decision` record (or uses `planAndRecord`). **The Executor must call `PlacementTelemetry.flush()` at the end of every turn.** `JsonlFileSink` buffers up to 64 records and writes with asynchronous I/O, so a crash can lose the turn in progress. `JsonlFileSink` is in its own entry point, `package:croptimum_orchestration/jsonl_log_sink.dart`, so the main library stays free of `dart:io`. It counts write failures in `errorCount` and sends them to the broadcast `errors` stream, so the app should listen from the start; a failure with no listener is only counted. Records follow decisions D4 to D6: JSON Lines, one file per run (`run-<runId>.jsonl`), whole-number units (`rttMs`, `upBps`, `downBps`), unknown values omitted. The ratios `batteryLevel` and `failureRate` stay 0 to 1 decimals, the one exception to D5. They hold no user text, photos, exact locations or tokens.
