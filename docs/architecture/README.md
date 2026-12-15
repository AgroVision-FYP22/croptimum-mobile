# Croptimum mobile and hybrid execution • v1

**12 December 2026 · earlier design proposal**

The [repository map](../../REPO_STRUCTURE.md) points to current component
guides. The schemas, configuration and algorithms here are candidate
designs for comparison. The [Planner guide](../../packages/croptimum_orchestration/lib/src/planner/README.md)
captures the subsequent discussion on compact specialist graphs.

A farmer asks what is on a leaf and whether rain is forecast tomorrow. The phone can analyse the photograph while a remote weather task runs. If the farmer changes the crop, only work that used the crop needs to run again. Weather may stay valid. The language model may still need to process the weather text again because earlier tokens changed. This distinction drives the design and the main experiment.

## Read in implementation order

| Design document | Decisions covered from `croptimum_mobile_architecture.md` |
|---|---|
| [Plan and worker contracts](../contracts/runtime.md) · [Plan schema](../contracts/plan.schema.json) · [independent](../contracts/leaf-rain.json) and [dependent](../contracts/field-review.json) examples | 14.2, 14.3, 14.8. Planner, typed operations, registry and dispatch |
| [Execution and recovery](execution.md) · [SQLite schema](blackboard.sql) | 14.4–14.7, 14.9, 14.15. State, events, revisions, joining and Judge |
| [Components and local evidence](components.md) | 14.1, 14.10, 14.13. Package dependencies, seven roles, model hosts, packs and UI |
| [Resource policies](policies.md) | 14.11–14.12. Device observations, mode, admission, placement and KV lifecycle |
| [Cloud boundary](../contracts/bridge.md) | 14.14–14.15. Existing whole turns, proposed task delegation and reconciliation |
| [Validation and journal experiments](../research/evaluation.md) | 14.16 and experimental parts of 14.10–14.13. Tests, baselines and selection rules |
| [Decision record](../decisions/0001-mobile-execution.md) | Trade-offs, alternatives and review triggers |

This proposal predates the Flutter and Dart scaffold. Fields, transition rules, numerical limits and model candidates here are examples for evaluation.

## System boundary

```mermaid
flowchart TD
  UI[Flutter features] <--> Repo[Chat Repository]
  Repo --> Mode[Resolve mode and persist owner]
  Mode -->|Cloud| Chat[Existing backend chat]
  Chat --> Graph[Cloud graph and judge]
  Graph -->|Judged turn via backend| Repo
  Mode -->|Mobile or Hybrid| Plan[Planner and validator]
  Plan --> EX[Workflow Executor]
  EX <--> BB[Versioned Blackboard and SQLite]
  EX <--> DAG[Dependency Engine]
  EX --> Policy[Placement and registry]
  Monitor[Resource Monitor] --> Policy
  Monitor --> KV[KV Controller]
  KV -->|Cost estimate| Policy
  Policy --> Dispatch[Dispatcher]
  Dispatch --> Local[Local worker and tools]
  Local <--> Hosts[Knowledge, vision and SLM hosts]
  Hosts <--> KV
  Dispatch -->|Hybrid only| Bridge[Proposed gateway task API]
  Bridge --> Remote[One cloud worker]
  Remote -->|Via gateway| Check[Validate result and versions]
  Local --> Check
  Check --> EX
  EX -->|After Judge decision| Repo
```

The mode resolver and placement policy answer different questions. The former commits the coordinator and allowed sites once. The latter selects one implementation per invocation. The graph and cache controller likewise answer different questions. The graph proves which artifacts remain current. The controller verifies whether inference state can be reused and estimates what is worth retaining.

## What the team is investigating

The December 8 consolidated report (physical pp. 3–6, 14–21, 28–31) expands the December 7 offline KV proposal (pp. 2–11). The offline design is the controlled setting for isolating cache effects. The broader study adds connected execution and human corrections. Croptimum supplies realistic photo, environmental and knowledge workloads for a systems paper targeting *Sensors*.

1. **Primary.** Can adaptive loading and retention of fixed local role checkpoints reduce whole-app peak RAM relative to keeping them all resident, while avoiding restore latency when resources permit? Compare with fixed on-demand restore and full prefill as well. See the [adaptive loading decision](../decisions/0002-adaptive-role-kv-loading.md).
2. **Placement** — under changing connectivity and resource limits, which feasible site should perform each task?
3. **Correction** — can the system reproduce a fresh answer with less work after a person corrects an input or finding?

The original thesis and archived plans motivate these questions. Agent-count adaptation, model training, a separate explanation auditor and risk arbitration are outside the three claims. The sub-1 GB target is exploratory. The older cache-only tracker needs the placement, integration and domain evaluation in the [study plan](../research/evaluation.md).

## Source review and integration constraints

Paths below are relative to the sibling `product-agrovision` checkout at `1cd2d2c`. Findings reflect local source inspection, not a deployed service test.

| What exists | Consequence for mobile |
|---|---|
| `agentic-engine/src/graph/{builder,routing,state}.py` and `agents/workers/registry.py` under the same `src`. Four registered specialists, merged wave barrier, peer requests and an orchestrator-owned synthesis and Judge. A failed prerequisite can unblock cloud dependents. | Preserve the single scheduling authority. Explicitly type missing inputs and block mandatory consumers. Use task IDs so two operations of one role remain distinct. History is a mobile role. |
| `contracts/{planning,messages,turn_context}.py`, `agents/orchestrator/orchestrator.py` and `graph/requeue.py`. Cloud dependencies use agent names. Corrections expand to dependents and reuse other results. | Add versioned reads and invocation identity. Keep human corrections distinct from Judge retries. Never silently treat a cloud agent ID as a mobile task ID. |
| `agentic-engine/src/main.py`, `graph/{snapshot,reasoning,checkpointer}.py` and `backend/src/services/chat_service.py`. A session connects the transcript and engine thread. Internal audit snapshots, resumable state and public progress differ. | Keep the three representations separate. The backend client parses citations but the service and chat response omit them. A synced transcript cannot reconstruct engine history. |
| `agentic-engine/src/agents/orchestrator/judge.py` and `grounding/`. The regulatory check runs even if semantic evaluation is disabled. The semantic check can approve on model failure. | Mobile requires deterministic gates on every path. Compare policy differences explicitly. Never expose rejected drafts. |
| `backend/src/ingestion/sources/` and `shared/src/agrovision_shared/rag/` define ingestion and collection contracts. `embedding.py` specifies LAION while both visual worker constants select OpenAI and `shared_clip.py` requests QuickGELU. | Verify index creation manifests and query parity before using cloud vision as a reference. This discrepancy alone cannot establish which weights built deployed indexes. |
| The local cloud-side proposal `docs/offline-mobile-architecture.md` suggests a mobile CLIP index and Judge publication. | Follow the supplied mobile baseline for classifier plus text retrieval and Executor finalization. Keep its useful distinction between durable artifacts, visible steps and disposable KV. |

**First build** — run the [leaf and rain fixture](../contracts/leaf-rain.json) with fake workers, a dated offline forecast and a simulated crop correction. In parallel with that implementation milestone, measure real prefix sizes and reclamation on one phone. Add a real remote weather task only after the backend supports task identity and status lookup.
