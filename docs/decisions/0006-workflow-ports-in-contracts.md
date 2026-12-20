# ADR 0006 • Workflow ports live in the contracts package

**Proposed · 18 December 2026**

## Context

The Workflow Executor calls a `TaskRunner` for each task and a `WorkflowFinalizer` at the end of a turn. Both interfaces, and the types they use (`FinalizationProposal`, `SettledGap`), were declared inside `croptimum_orchestration`. The agents that implement them (weather today, the Synthesizer and Judge) live in `croptimum_agents`. [AGENTS.md](../../AGENTS.md) forbids a package from importing orchestration unless it is the app, and says cross-package ports belong in `croptimum_contracts`. Agents therefore could not implement the ports they exist to serve without a rule being broken.

## Decision

Move `TaskRunner`, `WorkflowFinalizer`, `FinalizationProposal` and `SettledGap` to `croptimum_contracts`. Orchestration imports them from contracts. `TaskRunner` uses the workflow-layer `TaskInvocation` and `TaskOutcome` types defined in [ADR 0004](0004-workflow-and-worker-contract-layers.md). Add `WorkflowEventSource` as a port for following a turn.

## Alternatives considered

| Alternative | Outcome |
|---|---|
| Leave the ports in orchestration and write adapter classes in the app | Rejected. Every agent would need an adapter, and the real boundary would be hidden in the composition root. |
| Let `croptimum_agents` import `croptimum_orchestration` | Rejected. It breaks the dependency rule and invites cycles. |
| Put the Synthesizer and Judge in orchestration | Rejected. The package guides place them with the agents, and orchestration would own wording and evidence rules. |

## Consequences

- Consumers import the workflow ports from `croptimum_contracts`.
- Agents depend only on contracts, as the repository rules require.
- Contract changes to these ports now follow the contract change process: documentation, all implementations and tests together.

Revisit if the executor gains a second kind of finalizer that needs orchestration types.
