# Croptimum — Mobile System

Croptimum is an agricultural decision-support system built around a multi-agent architecture. It coordinates specialist capabilities for crop, disease, pest, soil, and weather assessment, then produces evidence-grounded guidance.

This repository contains the **Flutter mobile application and its on-device runtime**. It does not contain the cloud backend implementation (FastAPI services, Python/LangGraph orchestration, cloud agents, or cloud infrastructure). The mobile-side cloud gateway/client and synchronization boundary are included because the mobile application must be able to delegate work in hybrid mode.

> **Architecture baseline:** `docs/architecture/` should contain the finalized architecture specification. The design in this repository should preserve its key separation: the SLM proposes work; validated deterministic orchestration controls execution; agents perform bounded operations; and the Blackboard preserves shared workflow information.

## Repository structure

```text
croptimum/
├── apps/
│   └── mobile/                         # Flutter application (composition root)
│       ├── lib/
│       │   ├── app/                    # App bootstrap, routing, dependency wiring
│       │   ├── core/                   # App-wide utilities and shared UI foundations
│       │   └── features/
│       │       ├── chat/               # Conversational UI and Chat Repository adapter
│       │       ├── analysis/           # Analysis request/results presentation
│       │       ├── history/             # Previous analyses and conversation history
│       │       ├── settings/            # Execution preferences, consent, settings
│       │       └── onboarding/          # First-run setup and permissions
│       ├── assets/
│       │   ├── images/
│       │   ├── icons/
│       │   ├── fonts/
│       │   └── models/                 # Packaged model assets only when appropriate
│       ├── test/
│       └── integration_test/
│
├── packages/
│   ├── croptimum_contracts/            # Shared typed contracts and schemas
│   ├── croptimum_blackboard/           # Shared workflow state + SQLite persistence
│   ├── croptimum_agent_runtime/        # AgentWorker, Registry, capabilities, Tool Host
│   ├── croptimum_orchestration/        # Mobile orchestrator and deterministic workflow
│   ├── croptimum_agents/               # Mobile specialist worker implementations
│   ├── croptimum_local_ai/             # Local SLM and vision inference runtimes
│   ├── croptimum_knowledge/            # Offline knowledge retrieval and evidence
│   ├── croptimum_device_runtime/       # Device/network resource observations
│   └── croptimum_cloud_bridge/         # Mobile-side cloud gateway client
│
├── knowledge_packs/
│   ├── sources/                        # Curated source material and source metadata
│   ├── manifests/                      # Pack versions, provenance, compatibility
│   └── README.md
│
├── ml/
│   ├── experiments/                   # Local model experiments and evaluation notes
│   ├── conversion/                    # Model conversion/quantization workflows
│   └── README.md
│
├── evaluation/
│   ├── datasets/                      # Evaluation data or pointers (respect licensing)
│   ├── scenarios/                     # End-to-end workflow scenarios
│   ├── benchmarks/                    # Latency, memory, energy and quality results
│   └── README.md
│
├── docs/
│   ├── architecture/                  # Architecture baseline and diagrams
│   ├── decisions/                     # Architecture Decision Records (ADRs)
│   ├── contracts/                     # Contract and schema specifications
│   ├── design/                        # Detailed component designs
│   ├── testing/                       # Test strategy and test plans
│   └── development/                   # Setup and development guides
│
├── scripts/                           # Repeatable development/build utilities
├── .github/
│   ├── workflows/                     # CI checks
│   ├── ISSUE_TEMPLATE/
│   └── PULL_REQUEST_TEMPLATE.md
│
├── AGENTS.md
├── CONTRIBUTING.md
├── README.md
├── REPO_STRUCTURE.md
├── analysis_options.yaml               # Shared Dart analysis configuration (if adopted)
└── melos.yaml                          # Workspace orchestration (if using Melos)
```

Each Dart package should have its own `pubspec.yaml`, `README.md`, `lib/`, and `test/` directory. Add deeper subfolders only when they represent a meaningful responsibility or domain boundary; avoid creating a package for every class.

## Package responsibilities

| Package | Responsibility | Must not own |
|---|---|---|
| `croptimum_contracts` | Typed task requests/results, plans, capabilities, execution context, evidence references, errors, versioned schemas | Flutter widgets, persistence implementation, orchestration policy |
| `croptimum_blackboard` | Blackboard API, in-memory runtime store, SQLite persistence, entry versioning and change notifications | Agent selection, task scheduling, UI state |
| `croptimum_agent_runtime` | `AgentWorker` contract integration, Agent Registry, capability matching, deterministic Tool Host interfaces | SLM-based routing, workflow lifecycle |
| `croptimum_orchestration` | Execution Mode Resolver, Planner integration, plan validation, Workflow Executor, Dependency Engine, Placement Policy, dispatcher, retries and turn lifecycle | Domain-specific agricultural analysis, widget logic |
| `croptimum_agents` | Disease, Pest, Soil, Weather and History workers; synthesis and Judge roles where implemented as workers | Unrestricted Blackboard mutation or orchestration control |
| `croptimum_local_ai` | Local SLM Host, Local Vision Runtime, model lifecycle and KV Cache Controller integration | Task graph scheduling or policy decisions |
| `croptimum_knowledge` | Curated offline knowledge, SQLite FTS5 retrieval, manifests, provenance and Evidence Manager | Live weather truth or cloud vector infrastructure |
| `croptimum_device_runtime` | Device/network observations: memory pressure, battery, thermal state, storage and connectivity | Placement decisions or KV-cache eviction policy |
| `croptimum_cloud_bridge` | Authenticated, versioned mobile client for typed task delegation and cloud API communication | Cloud server implementation or cloud-owned workflow orchestration |

### Important architectural boundaries

- The Flutter app is the **composition root**: it wires concrete package implementations together.
- UI widgets communicate through feature/application interfaces and repositories. They do not call agents or orchestrator internals directly.
- The mobile orchestrator owns the lifecycle of a mobile-owned turn. In hybrid mode, cloud execution is delegated work; it does not take ownership of that turn.
- The Execution Mode Resolver selects the initial mode. The Placement Policy makes per-task placement decisions during execution.
- The Planner may use the SLM to propose a structured task graph. The plan must be validated before any task is dispatched.
- After planning, registry lookup, capability checks, dependency evaluation, dispatch, state transitions, retries and persistence should use deterministic application logic.
- Agents return structured results. The orchestrator validates and commits accepted results to the Blackboard.
- The Resource Monitor observes device/network conditions. Placement Policy chooses execution location; the KV Cache Controller manages cache lifecycle.
- Initial offline retrieval uses curated text and SQLite FTS5. Do not assume a full local multimodal vector-RAG pipeline.
- Evidence provenance, timestamps, freshness and uncertainty must remain available to synthesis and Judge validation.

## Dependency direction

A useful high-level dependency direction is:

```text
apps/mobile
   ├── croptimum_orchestration
   ├── croptimum_blackboard
   ├── croptimum_agent_runtime
   ├── croptimum_agents
   ├── croptimum_local_ai
   ├── croptimum_knowledge
   ├── croptimum_device_runtime
   └── croptimum_cloud_bridge

croptimum_orchestration
   ├── croptimum_contracts
   ├── croptimum_blackboard (through its public API)
   ├── croptimum_agent_runtime (through its public API)
   └── croptimum_device_runtime (through abstractions)

croptimum_agents
   ├── croptimum_contracts
   ├── croptimum_agent_runtime
   ├── croptimum_knowledge
   └── croptimum_local_ai (only where required)

croptimum_blackboard ──> croptimum_contracts
croptimum_agent_runtime ──> croptimum_contracts
croptimum_knowledge ──> croptimum_contracts
croptimum_cloud_bridge ──> croptimum_contracts
```

Keep dependencies flowing toward contracts and abstractions. Avoid circular package dependencies. The exact dependency graph should be recorded and reviewed as implementation decisions are made.

## Suggested implementation sequence

1. `croptimum_contracts` — agree on versioned task, plan, result and evidence contracts.
2. `croptimum_blackboard` — implement in-memory state, persistence boundaries and notifications.
3. `croptimum_agent_runtime` — define workers, registry, capabilities and tool interfaces.
4. `croptimum_orchestration` — implement plan validation and deterministic workflow lifecycle.
5. `croptimum_device_runtime` and `croptimum_local_ai` — add platform observations and local inference behind abstractions.
6. `croptimum_knowledge` — add curated packs, FTS5 retrieval and evidence provenance.
7. `croptimum_agents` — implement bounded agricultural specialist workers.
8. `croptimum_cloud_bridge` — implement typed delegation and error handling.
9. `apps/mobile` — integrate the packages through the app composition root and build the user experience.

The sequence is a practical starting point, not a requirement to finish every package before prototyping the UI.

## Development status

This repository structure is an initial organization proposal. It does not imply that all packages or runtime capabilities already exist. Add package manifests, implementations, tests and CI incrementally. Record unresolved design choices in `docs/` rather than silently treating them as settled.

## Documentation map

- `AGENTS.md` — instructions and architectural guardrails for AI coding agents and contributors.
- `CONTRIBUTING.md` — development workflow, code quality, testing and pull request expectations.
- `REPO_STRUCTURE.md` — expanded folder and package guide.
- `docs/architecture/` — finalized architecture specification and diagrams.
- `docs/decisions/` — decisions that refine or change the baseline.
