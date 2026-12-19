# Contributing to Croptimum

Thank you for contributing to Croptimum. This guide describes the expected workflow for changes to the mobile repository.

## 1. Before starting

1. Read the root `README.md` and `AGENTS.md`.
2. Read the relevant package-level `README.md` and design notes.
3. Use [the repository map](REPO_STRUCTURE.md) to find the package or app that owns the change.
4. Search `docs/decisions/` for existing decisions related to your change.
5. For cross-package work, identify the contract owner before editing implementations.

If the proposed change conflicts with an architectural invariant, discuss it and record an Architecture Decision Record (ADR) before or alongside implementation.

## 2. Repository scope

This repository is for the Flutter mobile application and mobile-side runtime. The cloud backend implementation is maintained separately.

Contributions may include:
- Flutter UI and feature workflows.
- Dart contracts, orchestration and Blackboard packages.
- Mobile agent workers and deterministic tools.
- Local SLM/vision runtime integrations.
- Offline knowledge retrieval and evidence handling.
- Device/network resource monitoring.
- Mobile cloud delegation and synchronization clients.
- Tests, evaluation tooling and documentation.

Do not add FastAPI servers, Python/LangGraph cloud orchestration, cloud agents or cloud infrastructure here.

## 3. Development setup

Use Flutter 3.50.3 with its bundled Dart 3.14.3 SDK. Select that Flutter SDK in your editor and terminal. The workspace enforces Flutter 3.50.3 as its minimum version. The committed `pubspec.lock` records the shared dependency versions for the app and packages.

Configure Android SDK platform 36 and Java 17. The Android build uses Android Gradle Plugin 9.1.1, Kotlin 2.4.10 and Gradle 9.3.1. Prepare the Pest Agent bundle as described in [the app guide](apps/mobile/README.md#offline-pest-analysis) before building Android.

Kotlin incremental compilation is disabled because the LiteRT plugin cache fails when the checkout and Pub cache are on different Windows drives. Kotlin sources are recompiled when needed, which can increase rebuild time.

From the repository root, verify the SDK, install the locked workspace dependencies and analyze the Dart code.

```bash
flutter --version
flutter doctor
flutter pub get --enforce-lockfile
flutter analyze
```

Run the Flutter app and its smoke test from the app directory.

```bash
cd apps/mobile
flutter test
flutter run
```

Run package tests from the package directory as its logic and test suite are added.

```bash
cd packages/<package_name>
dart analyze
dart test
```

## 4. Branch and commit workflow

- Create a focused branch from the agreed base branch.
- Use descriptive branch names, for example:
  - `feat/blackboard-sqlite-store`
  - `feat/dependency-engine`
  - `fix/cloud-bridge-timeout`
  - `docs/mobile-runtime-design`
- Keep changes focused and reasonably small.
- Use clear commit messages, for example:
  - `feat(orchestration): validate task dependencies`
  - `test(blackboard): cover persisted entry recovery`
  - `docs(knowledge): describe offline pack manifest`

Do not combine unrelated refactoring, feature work and formatting changes in one commit unless necessary.

## 5. Coding guidelines

- Follow Dart formatting and lint rules.
- Prefer explicit types and small, cohesive components.
- Keep public APIs minimal and document non-obvious behaviour.
- Use dependency injection at composition boundaries.
- Keep platform-specific code behind interfaces.
- Avoid circular dependencies between packages.
- Do not let UI code contain orchestration or domain execution logic.
- Do not let agents mutate arbitrary Blackboard entries.
- Keep asynchronous error, timeout and cancellation behaviour explicit.
- Never commit credentials, access tokens, private user data or unapproved datasets.

Run formatting and static analysis before submitting:

```bash
dart format .
flutter analyze
```

Run the relevant package and app tests as well. If the repository later defines standardized Melos or CI commands, prefer those.

## 6. Architecture-specific contribution rules

### Planning and orchestration

- Planner output is a proposal, not an executable command.
- Validate agent IDs, operations, task IDs, input schemas, dependency references, cycles and policy constraints before dispatch.
- Keep ordinary scheduling, dependency readiness, retries, task state transitions and dispatch deterministic.
- Do not add SLM calls for routine registry lookup, tool selection or state management.
- Keep initial execution-mode selection separate from per-task placement.

### Agents and tools

- Workers should have bounded responsibilities and typed inputs/outputs.
- Declare supported operations, schemas, capabilities and execution-site constraints.
- Use predefined tool pipelines for routine operations.
- Return structured results; the orchestrator is responsible for accepting and committing results.

### Blackboard

- Keep the in-memory runtime representation and SQLite persistence behind the Blackboard API.
- Version entries and preserve the information needed for provenance and invalidation.
- Store references to large image/binary artifacts rather than embedding them in ordinary workflow entries.
- Test recovery, concurrent access assumptions, notifications and duplicate result handling.

### Local intelligence and knowledge

- Keep local model runtimes behind stable interfaces.
- Verify model/runtime capabilities rather than assuming support for a particular cache or inference feature.
- Initial offline retrieval should use curated text, metadata and SQLite FTS5.
- Propose semantic/vector retrieval only with an evaluation plan demonstrating its value on target devices.
- Preserve source provenance, retrieval time, freshness and uncertainty.

### Resource management

- Resource Monitor reports device/network observations.
- Placement Policy decides task execution location.
- KV Cache Controller manages cache lifecycle.
- Do not combine these responsibilities into one policy-heavy class.

### Hybrid cloud delegation

- The mobile orchestrator remains the owner of a mobile-owned hybrid turn.
- The cloud bridge sends typed, versioned requests and validates correlated responses.
- Handle offline conditions, timeouts, authentication errors, duplicate responses and incompatible schemas.
- Do not implement cloud server functionality in this repository.

## 7. Testing requirements

A contribution should include tests proportionate to its risk.

| Change | Expected tests |
|---|---|
| Shared contracts | Serialization/deserialization, required fields, version compatibility, invalid payloads |
| Blackboard | Read/write, versioning, notifications, SQLite persistence and recovery |
| Registry/runtime | Capability matching, unsupported operations, worker availability |
| Planner validation | Valid plans, malformed plans, unknown operations, duplicate IDs and dependency cycles |
| Dependency Engine | Readiness, parallel branches, blocked tasks and invalidation |
| Workflow Executor | State transitions, retries, cancellation, timeouts and idempotency |
| Placement Policy | Feasibility constraints, preferences, unavailable resources and fallback |
| Local AI | Input validation, missing model, inference errors and resource limits |
| Knowledge | Metadata filtering, FTS5 retrieval, stale sources and provenance |
| Cloud bridge | Auth errors, timeout, malformed response, correlation and duplicate response |
| Flutter UI | Widget tests and integration tests for critical flows |

Do not make unit tests depend on a live SLM, live weather service or cloud backend. Use deterministic fakes at those boundaries. Add a separate opt-in integration/evaluation path for real model or network experiments.

For workflow changes, consider these failure scenarios:
- A required dependency fails.
- An upstream result changes after downstream work has completed.
- A delegated cloud task times out or returns after a retry.
- Connectivity disappears during a hybrid turn.
- The local model is unavailable or the device is under memory pressure.
- The Judge requests revision or abstention.
- A knowledge source is stale or has incomplete provenance.

## 8. Documentation expectations

Update documentation when a change affects:
- Package responsibilities or dependency direction.
- Public contracts or schema versions.
- Workflow states or task lifecycle.
- Agent capabilities or supported operations.
- Execution placement or fallback behaviour.
- Local model/runtime requirements.
- Knowledge-pack formats or provenance.
- Cloud API expectations.
- Setup, build or test commands.

Use ADRs for decisions with lasting architectural impact. A useful ADR includes:
- Context and problem.
- Decision.
- Alternatives considered.
- Consequences and trade-offs.
- Status and date.

Keep helper `README.md` files in non-obvious folders concise and practical. State what belongs there, what does not, and how to test it.

## 9. Pull request checklist

Before opening a pull request, confirm:

- [ ] The change is within the mobile repository scope.
- [ ] Relevant architecture and package documentation were reviewed.
- [ ] Package boundaries and dependency direction are preserved.
- [ ] Public contracts are typed and versioned where appropriate.
- [ ] Plan/model output is validated before execution.
- [ ] Failure paths and edge cases are handled.
- [ ] Tests were added or updated.
- [ ] Formatting, analysis and relevant tests pass.
- [ ] No secrets, private data, generated build output or unapproved datasets are included.
- [ ] Documentation and ADRs were updated where needed.
- [ ] Implemented behaviour is distinguished from future plans.

## 10. Questions and proposals

For unclear requirements or architectural changes, open a discussion or issue before implementing a broad change. Include the relevant package, the behaviour being proposed, why the current boundary is insufficient, alternatives considered and the expected testing impact.
