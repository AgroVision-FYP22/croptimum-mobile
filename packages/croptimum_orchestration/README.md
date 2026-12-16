# Croptimum orchestration

The mobile orchestrator manages the lifecycle of phone-owned Mobile and Hybrid turns. The initial Mode Resolver selects ownership. A cloud-owned turn goes through the Bridge to the cloud coordinator. For a phone-owned turn the Planner proposes work, the Dependency Engine identifies the ready set, and the Executor calls the Placement Policy and dispatches the admitted tasks. The Executor acts on the Judge outcome.

| Module under `lib/src/` | Design guide |
|---|---|
| [planner](lib/src/planner/README.md) | One local SLM call for each phone-owned free-text query and a compact proposal of specialist tasks |
| [plan_validation](lib/src/plan_validation/README.md) | Expand and validate inputs, operations and graph shape before dispatch |
| [workflow_executor](lib/src/workflow_executor/README.md) | Turn lifecycle, scheduling, dispatch, result handling, retries and finalization |
| [dependency_engine](lib/src/dependency_engine/README.md) | Readiness, version tracking and selective recomputation |
| [mode_resolver](lib/src/mode_resolver/README.md) | Initial turn ownership and allowed sites, before planning |
| [placement](lib/src/placement/README.md) | Per-task feasibility and deterministic implementation ranking |

Keep policy and execution independent of Flutter UI. Depend on shared contracts or the agent runtime for boundaries. Shared contracts, the injected local Planner adapter, strict proposal decoder, deterministic plan validator, snapshot-based dependency engine, Mode Resolver, deterministic workflow dispatch/finalization logic, per-task placement baseline, and catalog-backed placement request builder are implemented. The app's live placement context source and registry resolver, constrained graph lookahead, persistent Blackboard implementation, and concrete synthesis/Judge adapter remain to be implemented. Use fake model adapters, workers, finalizers, and controllable device and network observations in orchestration tests.
