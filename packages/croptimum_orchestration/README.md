# Croptimum orchestration

The mobile orchestrator manages the lifecycle of phone-owned Mobile and Hybrid turns. The initial Mode Resolver selects ownership. A cloud-owned turn goes through the Bridge to the cloud coordinator. For a phone-owned turn the Planner proposes work, the Dependency Engine identifies the ready set, and the Executor calls the Placement Policy and dispatches the admitted tasks. The Executor acts on the Judge outcome.

| Module under `lib/src/` | Design guide |
|---|---|
| [planner](lib/src/planner/README.md) | One local SLM call for each phone-owned free-text query and a compact proposal of specialist tasks |
| [plan_validation](lib/src/plan_validation/README.md) | Expand and validate inputs, operations and graph shape before dispatch |
| [workflow_executor](lib/src/workflow_executor/README.md) | Turn lifecycle, scheduling, dispatch, result handling, retries and finalization |
| [dependency_engine](lib/src/dependency_engine/README.md) | Readiness, version tracking and selective recomputation |
| [placement](lib/src/placement/README.md) | Initial mode resolution and constrained lookahead over the remaining task graph. The Mode Resolver is implemented; Placement Policy is in progress |

Keep policy and execution independent of Flutter UI. Depend on shared contracts or the agent runtime for boundaries. Test orchestration with fake workers, a fake Planner and controllable device and network observations.

## Implemented

| Module | What exists |
|---|---|
| `placement/mode/` | `ExecutionModeResolver`, `RequestProfileBuilder`, `RequestProfile`, `RequestFacts`, `PlanningCapability`, `ModeConfig`, `ReasonCodes`. The resolver is a pure function of a request profile, the user's settings and a resource snapshot. It makes no model call and reads no clock. In phase 1 `ModeConfig.gatewayConfigured` is false, so Cloud and Hybrid are infeasible: the resolver returns Mobile when Mobile is feasible, and otherwise no mode with reason codes, for example `live_data_unavailable` for market prices, `low_coverage` or `cannot_plan` |

The request profile's keyword lexicon is English only. Sinhala and Tamil terms are a later addition.

Planner, plan validation, Dependency Engine, Workflow Executor and Placement Policy are still planned.
