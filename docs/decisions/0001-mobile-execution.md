# ADR 0001 • Phone-owned hybrid execution and revision-safe reuse

**Proposed for v1 · 12 December 2026**

Scope is the mobile architecture and its required gateway contract. The proposal preserves the ownership invariants in the repository guidance. Team adoption and pilot calibration are pending.

## Context

The cloud service already coordinates entire chat turns. The new client must also work offline, delegate bounded work and accept corrections under limited memory. Whole-turn transport alone cannot safely delegate a node. The research needs separate controls for task placement, artifact replay and KV retention.

## Decisions and alternatives

| Decision | Alternative considered | Consequence and review trigger |
|---|---|---|
| Keep cloud chat for server-owned turns. Use explicit read-only task requests in Hybrid. | Send each remote subtask as a new chat or transfer ownership during an outage. | Requires new gateway endpoints, status storage and engine adapters. Reconsider handoff only with a separate reconciliation protocol. |
| Use a validated, bounded graph with reserved synthesis and Judge and a single serialized writer. Release dependents on committed inputs. | Mirror every cloud wave barrier or let workers dispatch peers. | Independent branches need not wait for unrelated siblings. Requires atomic claims, typed gaps and concurrency tests. Review dynamic expansion only if fixed plans miss relevant tasks. |
| Persist actual input versions and public results independently of inference state. | Restore a graph from UI tiles or reuse a suffix because a task is unchanged. | More storage and read tracking. A cache miss remains recoverable. Revisit granularity if conservative invalidation causes material wasted work. |
| Use classifier-led vision, curated text and SQLite FTS5 initially. | Port the cloud CLIP index or add a local VLM immediately. | Requires calibration with field photos and multilingual retrieval tests. Revisit when measured gaps justify extra memory. |
| Use one shared local SLM and a single heavy inference slot. Validate native KV operations before optimizing. | Multiple resident model contexts or unconditional preloading. | Limits parallel inference and peak overlap. Reconsider after physical profiling and strong baseline comparisons. |
| Keep stable contracts and place experimental heuristics behind replaceable policies. | Fix a scheduler, model and memory budget before profiling. | The runtime can compare hypotheses without changing ownership, validation or evidence quality. Freeze each experiment's configuration before evaluation. |

## Adoption criteria

Review the [design index](../architecture/README.md), verify the proposed cloud boundary with the backend team, then use the [pilot gates](../research/evaluation.md) to select the supported profiles. Record any later change to ownership, evidence policy or compatibility as a superseding decision.
