# M11. Placement foundations and logging

**Package:** `croptimum_orchestration` (`lib/src/placement/`) · **Depends on:** M02, M10

## Goal

The Placement Policy interface and types, the feasibility gates, the placement configuration file, three baseline policies, and the decision and outcome logging that feeds the simulator. No cost estimates or search yet (M12, M13).

## Read first

- [Methodology](../../../research/edge-cloud-methodology.md) A3, A6.1–A6.2, A6.9, B1, B2, B5, B6, B7
- [placement README](../../../../packages/croptimum_orchestration/lib/src/placement/README.md)
- [executor README](../../../../packages/croptimum_orchestration/lib/src/workflow_executor/README.md) (who calls placement)
- README decisions D4–D6, D9; conflicts C2, C4, C7; conventions.md section 7

## Files

Under `packages/croptimum_orchestration/lib/src/placement/`:

| File | Contents |
|---|---|
| `task_graph_view.dart` | Read-only view the Dependency Engine will implement: `taskIds`, `op(taskId)`, `dependencies(taskId)`, `readyTaskIds`, `fixedTaskIds`, `remainingTaskIds`. Include an in-memory implementation for tests |
| `option_estimate.dart` | Mean and p90 latency (ms), energy (mJ), bytes, quality 0..1; any value may be unknown |
| `implementation_option.dart` | taskId, implId, site, lane, estimate, `exposesSensitiveData` |
| `budgets.dart` | Remaining energy (mJ), data (bytes), deadline (ms), elapsed (ms) |
| `replan_trigger.dart` | Enum from A6.1: `tasks_ready`, `task_outcome`, `link_change`, `device_change`, `judge_revise`, `escalation` |
| `placement_context.dart` | Methodology B1 `PlacementContext` |
| `placement_decision.dart`, `placement_plan.dart` | Methodology B1 types plus `GateRejection { implId, gate, detail }` lists per task |
| `placement_policy.dart` | `abstract interface class PlacementPolicy { String get name; PlacementPlan plan(PlacementContext context); }` (escalation method arrives in M19) |
| `placement_config.dart` | Loader and validator for the config file |
| `gates.dart` | Pure gate functions (below) |
| `options_builder.dart` | Builds `ImplementationOption`s for remaining tasks from the Registry's `candidates(op)` and the turn's mode; estimates unknown until M12 |
| `policies/always_local.dart`, `always_cloud.dart`, `static_rules.dart` | Baselines |
| `log/placement_log_sink.dart` | Interface: `void write(LogRecord record)`, `Future<void> flush()`, `Future<void> close()` |
| `log/jsonl_file_sink.dart` | Buffered JSON Lines writer for a file path (dart:io) |
| `log/log_records.dart` | `ModeDecisionRecord`, `PlacementDecisionRecord`, `TaskOutcomeRecord` with `toJson` |
| `placement_telemetry.dart` | Facade the Executor calls: `recordMode`, `recordPlacement`, `recordOutcome` |

Config file: `packages/croptimum_orchestration/config/placement_config.v1.json` (shared with the simulator in M15). Fields: `configVersion`, `maxTasks` (8, C2), `criticality` per op (B6 values; synthesis/judge 1.0, disease/pest 0.9, weather/soil 0.6, history 0.3), `qualityFloor` per op, `freshness` per op (`maxAgeHours`, `cachedAllowedWithFlag`), gate limits (battery critical, thermal gate, memory margin, RTT, failure rate), `gatewayConfigured` (false), `searchTimeLimitMs` (50). Strict loader; unknown keys rejected.

## Gates (methodology A6.2)

Each gate is a pure function returning `null` (pass) or a `GateRejection` with a stable code:

| Applies to | Code | Rejects when |
|---|---|---|
| any | `mode_forbids` | cloud option in a Mobile turn (D9) |
| any | `not_ready` | Registry availability not ready |
| local | `model_missing`, `pack_missing` | required model or pack not installed (from Registry readiness reason) |
| local | `memory` | peak bytes known and above available memory minus margin; or available memory unknown for a heavy lane (`slm`, `vision`) |
| local | `thermal` | `slm`/`vision` lane and thermal ≥ severe |
| local | `battery_critical` | battery ≤ critical and not charging |
| local, live data | `stale_evidence` | evidence older than the op's freshness limit and flagged cached data not allowed |
| cloud | `gateway_not_configured`, `link_down`, `link_slow`, `link_unreliable` | as named; `degraded` link allowed only if the deadline fits the p90 estimate |
| cloud | `privacy` | sensitive data exposed and sharing policy forbids it |

Unknown inputs never pass a gate that needs them, except where the table says otherwise.

## Baseline policies

- `AlwaysLocal`: first feasible local option per remaining task (Registry order); none → blocked.
- `AlwaysCloud`: first feasible cloud option; none → blocked. (In phase 1 everything is blocked; that's expected.)
- `StaticRules` (methodology A9.2): cloud if feasible and (battery < 0.20 and not charging, or lane is `vision`); otherwise local; local if link down.
- All three: commit only tasks in `readyTaskIds`; others go to `tentative`; `bindingConstraint` names the gate that decided, or `policy_rule`; `blockedTaskIds` lists tasks with no feasible option, with their rejections.

## Logging (D4–D6)

Every record has `type`, `v: 1`, `at` (UTC) and `runId`. The app supplies the log directory; files are named `run-<runId>.jsonl`. Unknown values are omitted, never written as zero.

| `type` | Fields (units per D5) |
|---|---|
| `mode_decision` | `v`, `at`, `runId`, `turnId`, `preference`, `mode?`, `needsConsent`, `reasonCodes`, `warnings`, `snapshot`, `requestProfile`, `configVersion` |
| `placement_decision` | `v`, `at`, `runId`, `turnId`, `epoch`, `trigger`, `mode`, `policy`, `configVersion`, `snapshot`, `budgets`, `plansEvaluated`, `searchUs`, `commitNow`, `tentative`, `blocked` (with rejections), `estimate?`, `bindingConstraint`, `relaxed`, `runnerUp?` |
| `task_outcome` | `v`, `at`, `runId`, `turnId`, `taskId`, `attempt`, `op`, `implId`, `site`, `status`, `errorCode?`, `queueMs?`, `latencyMs`, `energyMj?`, `bytesUp?`, `bytesDown?`, `gate?`, `topScore?` |

- `JsonlFileSink`: appends; buffers up to 64 records or until `flush()`; writes on a background isolate or with async I/O (never blocks the caller); `flush()` at turn end is the Executor's job (document it). A write failure is surfaced through a `Stream<Object> errors` on the sink, never swallowed.
- Records contain no user text, images, exact locations or tokens.

## Tests

- Each gate on both sides of its limit, including unknown values.
- Mobile mode never selects a cloud option, across all policies.
- Only ready tasks in `commitNow`; tentative for the rest; blocked with reasons.
- Baselines on a three-task graph (two independent, one dependent) with local-only, cloud-only and both registrations.
- Config: valid file; unknown key; missing field; wrong types.
- Logging: each record type serialises with the expected keys and units; `JsonlFileSink` writes one line per record, flushes on demand, reports a write error (use a read-only temp file or a fake file system).
- Every `plan()` call in the tests produces exactly one complete `placement_decision` record through `PlacementTelemetry` (methodology B7 logging check).

## Acceptance criteria

- Policies and gates are pure; all I/O in the sink.
- The task-graph view interface is shared with the Executor/Dependency Engine owners for review (README section 9).
- Placement README: foundations and baselines implemented; estimates, lookahead and budgets planned.

## Commits

- `feat(orchestration): add placement types, config and feasibility gates`
- `feat(orchestration): add baseline placement policies`
- `feat(orchestration): log mode, placement and task outcome records`

## Notes from implementation (15 December 2026)

Types added beyond the file table, because the gates and the log need them:

- `OptionEstimate.peakMemoryBytes` (the memory gate; unknown until M12's profile store). Estimates are whole numbers in the log units.
- `ImplementationOption.availability` and `sensitiveData`. `exposesSensitiveData` is a getter. The privacy gate checks each kind (`photo`, `location`, `history`) against the `SharingPolicy`.
- `PlacementContext.epoch`, `sharing` and `evidenceAge` (by task; a missing entry means unknown). Ready and fixed task IDs come from `TaskGraphView` only. A Cloud-mode context is refused (A6.8).
- `PlacementPlan.rejections` (every option a gate removed, by task) and `plansEvaluated`; small `PlanEstimate` and `RunnerUp` types that stay null until M12 and M13.
- `SensitiveData`, `GateCode` and `ReplanTrigger` enums with wire names.

Decisions:

- **Gate order:** the first failing gate wins, in the order of the spec table: `mode_forbids`, readiness, then `memory`, `thermal`, `battery_critical`, `stale_evidence` for a local option, or `gateway_not_configured`, link, `privacy` for a cloud one. `GateRejection.detail` is a short stable code (`unknown_reading`, `above_limit`, a data kind for `privacy`, the Registry reason for `not_ready`).
- **Readiness reasons:** `model_missing` and `pack_missing` are reserved availability reasons that the caller of `AgentRegistry.setAvailability` must use for a local implementation. Anything else gives `not_ready`. Documented in the placement README.
- **Unknown readings:** never pass, as specified, with these literal readings of the table: an unknown peak memory does not reject; unknown free memory rejects `slm` and `vision` options only; unknown thermal rejects `slm` and `vision` options; unknown battery rejects unless charging is known to be true; unknown evidence age rejects a local option whose operation has a freshness limit, unless that operation allows flagged cached data (see the review fixes).
- **Link gate:** `up` and `degraded` both check RTT and failure rate; `degraded` must also have a deadline set with the option's p90 latency inside the time left (otherwise `link_slow`); `down`, `recovering` and unknown give `link_down`.
- **Baselines:** each returns its options in order of preference and the first one that passes the gates wins. `StaticRules` prefers the cloud for a battery below `staticRules.lowBatteryLevel` while known not to be charging, or for a task whose local option is on the `vision` lane, and otherwise local; the other site is the fallback. `bindingConstraint` is `gate:<code>`, `mode_mobile`, `policy_rule` or `no_options`. A task whose only options are on a site the policy never uses (for example `AlwaysLocal` with only a cloud implementation) is blocked with no rejections and `policy_rule`.
- **Descendants of a blocked task** are not marked blocked; the Dependency Engine tracks that.
- **One config source (M10 note):** `PlacementConfig.modeConfig` derives `datedLiveDataOps` from `freshness.cachedAllowedWithFlag` and `locationOps` from each operation's `sensitiveInputs`. The file lists `soil.profile` as a location operation, so the derived set is `{weather.forecast, soil.profile}`; `ModeConfig`'s own defaults still hold only `weather.forecast`. `ModeConfig.requiredMemoryBytes` is shared by the resolver and the memory gate.
- **Config file layout:** per-operation objects (`criticality`, `qualityFloor`, `sensitiveInputs`, optional `freshness`) under `operations`, gate limits under `limits`. It also holds `coverageMin` and `staticRules.lowBatteryLevel`. `maxTasks` (8) and `searchTimeLimitMs` (50) are stored and exposed, not enforced here. Quality floors other than disease's 0.6 are placeholders; nothing reads them yet.
- **Logging:** `PlacementTelemetry.recordPlacement(policy, context, plan, searchUs)` takes the search time from the caller, because the policies read no clock. `RequestProfile.toJson` was added for the mode record. `JsonlFileSink` uses asynchronous I/O (no isolate), serialises batches on one future chain, counts failures in `errorCount` and sends them to a broadcast `errors` stream. A failed batch is dropped and `flush()` still completes. Golden fixtures for the three records are in `test/fixtures/placement/`.
- **B7 logging check:** a test plans every policy through `RecordingPlacementPolicy` over registrations, modes, gateway settings and snapshots and asserts one complete `placement_decision` record per call. A seeded randomized test (seed 20261215) checks that no chosen option is gated and that only ready tasks are committed.

Still open (not for the review to settle, for the plan owner):

- Share `TaskGraphView` with the Executor and Dependency Engine owners (README section 9).
- Confirm `maxTasks` 8 with the plan-validation owner (C2).
- `README.md` status table and the `m11-done` tag follow the review.

## Review fixes (15 December 2026)

- **One record per plan, by construction:** `PlacementTelemetry.planAndRecord` calls the policy, times it with the monotonic clock and writes exactly one `placement_decision`; `RecordingPlacementPolicy` wraps a policy so the Executor cannot plan without logging. `recordPlacement` refuses a plan whose `planId` is not `<turnId>#<epoch>`. The baseline tests run through the wrapper and a `tearDown` check (`PlanRig`) that each `plan()` call produced exactly one complete record.
- **Log units (D5):** the logged snapshot (`LogSnapshot`) writes `rttMs` as whole milliseconds and `upBps` and `downBps` as whole bytes per second (1 kbit/s is 125 B/s). `batteryLevel` and `failureRate` stay 0 to 1 decimals; this is the one exception to D5 and is noted in ADR 0002 and the placement README. The contract's `rttMsEwma`, `failureRateEwma` and `*KbpsEstimate` names do not appear in logs. Fixtures were regenerated.
- **Degraded link:** the RTT and failure-rate limits apply to a degraded link too (`link_slow`, `link_unreliable`), before the p90-against-deadline check.
- **Cached evidence:** when an operation's freshness has `cachedAllowedWithFlag`, an unknown evidence age passes the stale-evidence gate. A local option that answers from evidence that is unknown or older than the limit adds the concession `cached_evidence:<taskId>` to the plan's `relaxedConstraints`, which the `placement_decision` record writes as `relaxed` (methodology A6.4, A6.9). The reason: a stale forecast flagged to the user is the case the flag exists for, so rejecting it for lack of an age would block work the operation allows, while recording it keeps the answer honest. Without that permission an unknown age still rejects.
- **JSONL sink:** `errors` is now a broadcast stream and is part of `PlacementLogSink`; a failure with no listener is dropped from the stream but counted in `errorCount`. A second `close()`, also a concurrent one, returns the same future. `JsonlFileSink` moved to `package:croptimum_orchestration/jsonl_log_sink.dart`, so the main library imports no `dart:io`.
- **Binding constraint in a Mobile turn:** when the turn's mode removed the policy's cloud first choice, the plan reports `mode_mobile` instead of `gate:mode_forbids`. This applies to every baseline, so `AlwaysCloud` in a Mobile turn also reports it. The rejections still list `mode_forbids`.
- **Fail fast on config coverage:** `PlacementOptionsBuilder` checks at construction that the config has an entry for every operation in the registry's `operationCatalog()` and throws `ArgumentError` naming the missing ones. Construct it after the registry is sealed.
- **Test added:** battery above critical with an unknown charging state passes the battery gate.

