# ADR 0004 • Workflow and worker contract layers

**Proposed · 19 December 2026**

Scope is the merge of the mobile orchestration runtime (Planner, Plan Validator, Dependency Engine, Workflow Executor, Blackboard state store) with the shared contracts, Agent Registry, Execution Mode Resolver and Placement Policy of [ADR 0003](0003-contracts-logging-and-placement-boundaries.md). [AGENTS.md](../../AGENTS.md) overrides this record where they disagree. Team review is pending.

## Context

Both lines of work defined contracts for the same concepts without seeing each other: `TaskRequest`, `TaskResult`, `ExecutionSite`, `ModePreference`, `ValidationIssue`, `PlacementDecision`, `PlacementPolicy` and `EvidenceReference`. A union of both would not compile, and two competing definitions of one concept would break the rule that shared contracts have one owner.

The two sides serve different needs. ADR 0003 defines strict, JSON-versioned contracts for the boundary that workers and the cloud bridge use (D1–D3), and defers input digests and read versions "until the Executor needs them" (D7). The Executor needs exactly those, plus revisions, retry timing and in-process typed values.

## Decisions

| # | Decision |
|---|---|
| L1 | **The worker wire layer is canonical.** `Correlation`, `TaskRequest`, `TaskResult`, `TaskInput`, `TaskPayload`, `TaskError`, `EvidenceReference`/`Freshness`, `ExecutionSite`, `ModePreference` and `AgentWorker` keep the ADR 0003 definitions and names. |
| L2 | **The workflow layer is a separate set of types with distinct names.** The Executor, Dependency Engine and Blackboard keep their own records: `TaskInvocation` (was `TaskRequest`), `TaskOutcome` (was `TaskResult`), `TaskCorrelation`, `ConsumedInputVersion`, `TaskState`, `WorkflowSnapshot`, `TaskRecordSnapshot`. They carry input digests, consumed versions, output digests and `retryAt`, which the wire layer does not carry. |
| L3 | **Name collisions are resolved by renaming the workflow type**, never by hiding or aliasing: `PlanValidationIssue` (was `ValidationIssue`), `TaskPlacementDecision` (was `PlacementDecision`), `TaskPlacementPolicy` and `TaskPlacementPolicyConfig` (were `PlacementPolicy`, `PlacementPolicyConfig`). `ModePreference.automatic` became `ModePreference.auto`. |
| L4 | **Plan-level placement keeps the name `PlacementPolicy`.** The per-task `TaskPlacementPolicy` stays behind the Executor's `TaskPlacementCoordinator` port as the interim baseline. |
| L5 | **Target: the Executor owns digests and consumed versions.** Today a `TaskOutcome` echoes `reads` and `outputDigest` from the runner and the Executor validates them. Once the `TaskRunner`-to-`AgentWorker` adapter exists, the Executor should compute both itself, because the wire `TaskResult` carries neither (AGENTS §6 and §9). |
| L6 | **Evidence staleness uses `Freshness`.** The Dependency Engine rejects reuse of a result whose evidence is `expired`, `unknown`, or past `validUntil`. `dated` evidence stays reusable, as ADR 0003 D22 requires for reference guidance. Evidence `version`, `taskId` and `sha256` existed only in the workflow layer's `EvidenceReference`. No consumer other than one test read them, and the task is still identified by the result's correlation, so they are dropped. |
| L7 | **One mode decision-maker.** `ExecutionModeResolver` (`placement/mode/`, ADR 0003 C6) decides the initial mode. Our earlier turn-level resolver was removed. `ResolvedTurnBuilder` derives the `ResolvedTurn` ownership record (coordinator, allowed sites, data permissions) from its `ModeDecision`. The removed resolver's capability-set inputs (`ModeCapabilities`, `TurnRequestProfile`, `ModeResolutionRequest`) are gone; per-need capability fit now comes from the Registry-derived `localCoverage` in `RequestProfile`. |

## Not yet implemented (known gaps)

- **No adapter from `TaskRunner` to `AgentWorker`.** The Executor calls its own `TaskRunner` port. Nothing yet turns a `TaskInvocation` into a wire `TaskRequest` for a registered worker and the `TaskResult` back into a `TaskOutcome`. Until it exists, the disease and pest workers are not driven by the Executor. This adapter is the next step and belongs in the app composition root or `croptimum_agent_runtime`.
- **Two placement layers.** The Executor does not call the plan-level `PlacementPolicy`, `PlacementTelemetry` or `RecordingPlacementPolicy`. The Dependency Engine does not yet implement `TaskGraphView`.
- Main's decision log records (`mode_decision`, `placement_decision`, `task_outcome`) are not written by the Executor.

## Open follow-ups from the mode consolidation

- **Snapshot freshness.** `ExecutionModeResolver` reads no clock, and the removed resolver rejected capability snapshots older than 15 seconds. Whatever builds `PlacementSnapshot` must reject or flag stale readings. That builder is not written yet.
- **Crop-context sharing.** The removed resolver gated cloud use on a crop-context permission. `SharingPolicy` has no such field, so `ResolvedTurnBuilder` keeps it off unless granted. Whether it needs its own setting is a privacy decision for the team.
- **Consent offers one mode.** `ModeNeedsConsent.alternatives` now holds the single mode the resolver proposes, not a list of feasible choices.

## Alternatives considered

| Alternative | Outcome |
|---|---|
| Rewrite the Executor and Blackboard directly on `TaskRequest`/`TaskResult`. | Deferred. It needs the digests and versions added to the wire contracts, a payload model that maps to typed slot values, and a rewrite of the Executor, Dependency Engine, Planner, Plan Validator and Blackboard store plus their tests. L2 and L5 keep that option open. |
| Keep the workflow `TaskRequest`/`TaskResult` names and namespace-import the wire layer. | Rejected: every file touching both layers would need prefixes, and exports would collide for any consumer of both barrels. |
| Drop the workflow contracts and keep only the wire layer. | Rejected: the wire layer has no revisions, retry timing or consumed-version tracking, which the review fixes depend on. |

## Consequences and review triggers

- Two parallel task contracts exist until the adapter is written. Review them together when it is.
- Revisit L2 if the wire contracts gain digests and read versions (ADR 0003 D7): the workflow layer could then wrap rather than duplicate them.
