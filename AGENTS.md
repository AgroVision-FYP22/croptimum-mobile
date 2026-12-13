# AGENTS.md — Croptimum Repository Guidance

This file defines repository-wide instructions for AI coding agents and human contributors. Start with the high-level architecture in `README.md`, then read the owning package's design guide from `REPO_STRUCTURE.md`. The earlier detailed proposals in `docs/` describe candidate designs.

## 1. Project scope

This repository contains the **Flutter mobile application and mobile-side runtime**.

In scope:
- Flutter UI, navigation, state presentation and app composition.
- Dart packages for contracts, Blackboard, orchestration, agent runtime, mobile workers, local AI, local knowledge, device monitoring, and the mobile-side cloud bridge.
- Mobile-side hybrid delegation and synchronization clients.
- Local model integration, offline knowledge and mobile evaluation.

Out of scope:
- Cloud backend implementation.
- FastAPI server applications.
- Python/LangGraph cloud orchestrator and cloud specialist-agent implementations.
- Cloud databases, vector infrastructure, deployment manifests and cloud infrastructure.

Do not add cloud server code to this repository merely because the mobile client communicates with it. The mobile cloud bridge is in scope.

## 2. Architectural invariants

Preserve these rules unless an approved Architecture Decision Record explicitly changes them.

1. **One authoritative coordinator per turn.** A mobile-owned turn remains owned by the Mobile Orchestrator, including in hybrid mode.
2. **No initial mid-turn ownership transfer.** If connectivity fails during a mobile-owned hybrid turn, pause, retry, use an allowed compatible local implementation, or report that execution cannot continue. Do not silently transfer turn ownership.
3. **Planner proposes; runtime disposes.** The Planner proposes a structured task graph. Deterministic validation and runtime policy decide whether and how it executes.
4. **Validate before dispatch.** Reject plans with unknown agents/operations, invalid identifiers or dependencies, missing/incorrect inputs, duplicate IDs, cycles, unsupported operations or invalid graph structure.
5. **Deterministic execution after planning.** Agent lookup, capability checks, predefined tool invocation, dependency readiness, scheduling, dispatch, retries, state transitions and result validation must not require an SLM.
6. **Blackboard remains the shared workflow information space.** Agents return structured results; the orchestrator validates and commits accepted results. Do not grant agents unrestricted mutation of workflow state.
7. **Separate initial mode from per-task placement.** The Execution Mode Resolver chooses the initial mobile/cloud/hybrid mode. Placement Policy chooses a feasible site for each task.
8. **Capability-based worker resolution.** The Agent Registry resolves implementations using declared operations, schemas, capabilities, execution sites, resource needs and availability. It is not an LLM router.
9. **Keep observation and decisions separate.** Resource Monitor reports observations. Placement Policy chooses execution placement. KV Cache Controller manages cache lifecycle.
10. **Preserve evidence quality.** Track provenance, source identifiers, retrieval times, freshness, uncertainty and task associations. Do not present stale offline data as live data.
11. **Constrained Judge outcomes.** Judge returns `PASS`, `REVISE` or `ABSTAIN`. Workflow Executor acts on the decision; Judge does not launch agents or mutate workflow state.
12. **No separate Publisher component.** Finalization and delivery belong to Workflow Executor and Chat Repository responsibilities.

## 3. Package ownership

- `croptimum_contracts`: shared, versioned data contracts and interfaces.
- `croptimum_blackboard`: Blackboard API, in-memory implementation, SQLite persistence, versions and notifications.
- `croptimum_agent_runtime`: worker integration, registry, capability resolution and Tool Host.
- `croptimum_orchestration`: mode resolution, planning integration, validation, workflow execution, dependency engine, placement, dispatch and lifecycle.
- `croptimum_agents`: bounded agricultural workers and synthesis/Judge worker implementations where appropriate.
- `croptimum_local_ai`: Local SLM Host, Local Vision Runtime and KV-cache integration.
- `croptimum_knowledge`: offline knowledge packs, FTS5 retrieval, evidence store and Evidence Manager.
- `croptimum_device_runtime`: platform-specific device and network observations.
- `croptimum_cloud_bridge`: mobile-side typed cloud API client, authentication transport, correlation and error mapping.
- `apps/mobile`: UI, feature composition, dependency injection and app lifecycle.

Do not create a new package for every class or subcomponent. Prefer a logical module inside the package that owns the responsibility.

## 4. Dependency and layering rules

- Packages must not import Flutter UI code unless the package is explicitly an app/UI package.
- Shared contracts should not depend on implementations, storage engines, platform APIs or UI frameworks.
- Keep package APIs small and expose implementation details only when required.
- Avoid circular dependencies. If two packages need to communicate, introduce or move the shared contract to `croptimum_contracts`.
- The app is the composition root. Concrete implementations are wired there; reusable packages should depend on abstractions.
- UI widgets must not directly invoke specialist workers, local models, databases or cloud endpoints.
- Do not let the cloud bridge become a second mobile orchestrator.

## 5. SLM and model-use rules

Use an SLM only where language reasoning provides value, such as flexible task decomposition, ambiguous-language interpretation, synthesis or semantic evaluation.

Do not use an SLM for:
- Agent lookup or routine routing.
- Capability matching.
- Predefined tool selection/invocation.
- Dependency checks or ready-task selection.
- Scheduling and concurrency control.
- State transitions, retries or timeouts.
- Schema validation or ordinary result processing.

Use one local planning inference for phone-owned free-text turns. Ask for a compact proposal of specialist operations and their input references. The executor controls synthesis and judging. Structured app actions can construct a plan directly. Treat model output as untrusted data and validate it.

Do not interpret a classifier score as a calibrated probability unless calibration has been measured and documented.

## 6. Blackboard and data integrity

- Store large binary assets outside the Blackboard; store stable references in entries.
- Include relevant turn/task identifiers, schema versions, execution site and consumed input/evidence versions in results.
- Make state transitions explicit and validate allowed transitions.
- Design retries to be idempotent or protect against duplicate side effects.
- Use versioning/invalidation to prevent downstream tasks from relying on obsolete upstream results.
- Persist important workflow state for recovery and history without making SQLite the only low-latency runtime representation.

## 7. Local knowledge and evidence

- Treat original curated source documents and their provenance as the source of truth; indexes are retrieval mechanisms.
- Initial mobile lexical retrieval should use SQLite FTS5 and structured metadata filtering.
- Add embedding/vector retrieval only after evaluation demonstrates meaningful benefit on-device.
- Record source, version, publication/retrieval dates and freshness metadata where available.
- Clearly distinguish cached/offline information from current live information.

## 8. Platform and resource handling

- Keep platform-specific APIs behind `croptimum_device_runtime` interfaces.
- Handle unavailable signals gracefully; not every platform exposes every metric.
- Avoid frequent polling that adds significant battery or CPU overhead.
- Resource observations inform decisions but do not themselves trigger placement or cache actions.
- Verify KV-cache features against the actual inference engine and model runtime before implementing assumptions about reuse or eviction.

## 9. Cloud bridge rules

- Send typed, versioned task requests; never expose arbitrary unrestricted tool execution.
- Handle authentication, authorization failures, timeouts, cancellation where supported, request limits, correlation IDs and structured error mapping.
- Treat cloud results as untrusted external input: validate schema, task/turn correlation and provenance before committing them.
- In hybrid mode, return delegated results to the mobile-owned workflow. Do not let cloud execution assume ownership of the turn.
- Do not include cloud service implementation code in this repository.

## 10. Testing expectations

For every meaningful change:
- Add or update unit tests for logic and validation.
- Add contract tests for serialized requests/results and schema compatibility.
- Test failure paths, not only successful execution.
- Test deterministic orchestration without requiring a live SLM or cloud service.
- Use fakes/mocks for platform, network, model and cloud boundaries.
- Add integration tests for cross-package workflows and Flutter integration tests for critical user journeys.
- Add performance/resource measurements when changing inference, retrieval, persistence or scheduling behaviour.

Important scenarios include invalid plans, dependency cycles, concurrent independent tasks, failed prerequisites, stale-result invalidation, retries, duplicate responses, network loss during hybrid delegation, missing local models, memory pressure, stale knowledge and Judge `REVISE`/`ABSTAIN`.

## 11. Change management

- Read the relevant package README and design notes before changing a boundary.
- If a change affects a cross-package contract, update the contract documentation and all implementations/tests in the same change.
- Record significant architectural changes in `docs/decisions/` using an ADR.
- Do not silently change the architecture baseline to match a convenient implementation.
- Update folder-level README/helper documents when a folder's purpose or boundary changes.
- Keep documentation factual: distinguish implemented behaviour from proposed or planned behaviour.

## 12. Coding practices

- Follow Dart style and the repository's `analysis_options.yaml`.
- Prefer clear names, small cohesive classes and explicit interfaces.
- Avoid hidden global state and service-locator access from deep inside packages.
- Make asynchronous cancellation, timeout and error behaviour explicit.
- Do not swallow exceptions or convert failures into apparently successful empty results.
- Keep secrets, tokens, personal data and private datasets out of source control.
- Do not commit generated build output, local databases, model weights or licensed datasets unless the repository explicitly documents why they are safe and necessary.

When uncertain, preserve the existing boundary, inspect nearby tests and documentation, and ask for clarification rather than inventing a new architectural rule.
