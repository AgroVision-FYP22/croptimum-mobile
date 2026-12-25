# Croptimum orchestration

The mobile orchestrator manages the lifecycle of phone-owned Mobile and Hybrid turns. The initial Mode Resolver selects ownership. A cloud-owned turn goes through the Bridge to the cloud coordinator. For a phone-owned turn the Planner proposes work, the Dependency Engine identifies the ready set, and the Executor calls the Placement Policy and dispatches the admitted tasks. The Executor acts on the Judge outcome.

| Module under `lib/src/` | Design guide |
|---|---|
| [planner](lib/src/planner/README.md) | One local SLM call for each phone-owned free-text query and a compact proposal of specialist tasks |
| [plan_validation](lib/src/plan_validation/README.md) | Expand and validate inputs, operations and graph shape before dispatch |
| [workflow_executor](lib/src/workflow_executor/README.md) | Turn lifecycle, scheduling, dispatch, result handling, retries and finalization |
| [dependency_engine](lib/src/dependency_engine/README.md) | Readiness, version tracking and selective recomputation |
| [placement](lib/src/placement/README.md) | Initial mode resolution (`placement/mode/`), plan-level `PlacementPolicy` with gates, baselines and decision logging, and the Executor-facing per-task baseline (`TaskPlacementPolicy`). Cost estimates, lookahead search and budgets are planned |


Keep policy and execution independent of Flutter UI. Depend on shared contracts or the agent runtime for boundaries. Test orchestration with fake workers, a fake Planner and controllable device and network observations.

## Implemented

| Module | What exists |
|---|---|
| `placement/mode/` | `ExecutionModeResolver`, `ResolvedTurnBuilder` (turns its `ModeDecision` into the `ResolvedTurn` ownership record: coordinator, allowed sites and data permissions), `RequestProfileBuilder`, `RequestProfile`, `RequestFacts`, `PlanningCapability`, `ModeConfig`, `ReasonCodes`. The resolver is a pure function of a request profile, the user's settings and a resource snapshot. It makes no model call and reads no clock. In phase 1 `ModeConfig.gatewayConfigured` is false, so Cloud and Hybrid are infeasible: the resolver returns Mobile when Mobile is feasible, and otherwise no mode with reason codes, for example `live_data_unavailable` for market prices, `low_coverage` or `cannot_plan` |
| `placement/router/` | `TurnRouter`: phone or cloud for a whole question, from the Mode Resolver's checks, fixed question signs and a points formula in `config/turn_router.v1.json`. Not compiled or connected to the app yet; see [ADR 0019](../../docs/decisions/0019-turn-router.md) |
| `placement/cost/` | `CostPolicy`: where each step of a hybrid turn runs, by the lowest expected cost, with `config/cost_policy.v1.json` and a `LinkHistory`. A pure calculation; `evaluation/placement_policy` is its Python copy. The app uses it only behind a development switch ([ADR 0027](../../docs/decisions/0027-place-by-cost.md)). Not tuned |
| `placement/` | `TaskGraphView` (read-only graph the Dependency Engine will implement) with an in-memory version, `PlacementContext`, `PlacementPlan`, `PlacementPolicy`, `PlacementConfig` (strict loader for `config/placement_config.v1.json`, which also derives the Mode Resolver's `ModeConfig`), `Gates` (the feasibility gates of methodology A6.2), `PlacementOptionsBuilder`, the baselines `AlwaysLocal`, `AlwaysCloud` and `StaticRules`, and decision logging: `PlacementTelemetry`, `PlacementLogSink`, `RecordingPlacementPolicy`, `JsonlFileSink` (in the separate entry point `jsonl_log_sink.dart`) and the `mode_decision`, `placement_decision` and `task_outcome` records. Estimates are unknown, so no policy yet weighs cost or quality |

The request profile's keyword lexicon is English only. Sinhala and Tamil terms are a later addition.

For placement, cost estimates and the profile store (M12), constrained lookahead (M13) and the budget manager (M14) are still planned.

Workflow layer: the injected local Planner adapter with strict proposal decoder, deterministic plan validator, snapshot-based Dependency Engine, `WorkflowExecutor` (dispatch, event-driven scheduling, retries, per-turn cancellation, finalization) and the per-task placement baseline `TaskPlacementPolicy` behind the `TaskPlacementCoordinator` port. Not yet implemented: the app's live placement context source, the adapter from `TaskRunner` to registered `AgentWorker`s, the Dependency Engine's `TaskGraphView` implementation for plan-level placement, constrained graph lookahead, a persistent Blackboard and the concrete synthesis/Judge adapter.
