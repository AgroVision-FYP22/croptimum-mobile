# ADR 0003 • Contracts, logging and placement boundaries

**Proposed · 14 December 2026**

Scope is the shared contracts, logging, disease agent, Agent Registry, Execution Mode Resolver, Placement Policy and Cloud Bridge covered by the [implementation plan](../plans/placement-and-disease-agent/README.md). [AGENTS.md](../../AGENTS.md) overrides this record where they disagree. Team review is pending, and nothing described here is implemented yet.

## Context

One contributor owns five components: the Disease agent (with its image classifier, on-device vision runtime and knowledge pack), Agent Registry, Execution Mode Resolver, Placement Policy and Cloud Bridge. The mobile system is built first, designed so the cloud can be added later without rework. It records data from the first run so placement weights can be tuned in a replay simulator. Other components depend on these choices, so the team should review them before code does.

## Decisions

### Contracts, data and logging

| # | Decision |
|---|---|
| D1 | Inside the app, packages pass Dart objects. JSON is used only where data leaves the running app: cloud messages, log files, test fixtures and the simulator. |
| D2 | JSON field names are `camelCase`. Enum values on the wire are `snake_case` strings (`out_of_scope`, `rate_limited`), as in [runtime.md](../contracts/runtime.md). |
| D3 | `toJson` / `fromJson` are hand-written, no code generation. Decoders are strict (see the plan's [conventions](../plans/placement-and-disease-agent/conventions.md)). Absent optional fields are omitted, never written as `null`. |
| D4 | Logs are JSON Lines: one object per line, one file per run, behind an interface so SQLite can replace the writer later. |
| D5 | Log units are whole numbers: milliseconds, bytes, millijoules; rates are bytes per second (`rttMs`, `upBps`, `downBps`). The simulator converts to s, KB, J. Ratios from 0 to 1 (`batteryLevel`, `failureRate`) stay decimals, because a whole number would lose them. This is the only exception. |
| D6 | Turn, attempt and request IDs are random UUID v4 strings. Task IDs are `t1`, `t2`… Timestamps are UTC RFC 3339 with milliseconds. Durations use a monotonic clock. |
| D7 | Contracts start minimal: only fields the components in the plan need. Input digests and read versions from runtime.md are added when the Executor needs them. |
| D8 | The owner of the plan drafts the shared contracts; the team reviews them before other packages depend on them. |
| D9 | A Mobile-mode turn never uses the cloud. A weak local result is marked uncertain and the app may offer a new Hybrid turn. Overrides methodology B8 item 7. |
| D10 | Operation names: `disease.identify`, `disease.lookup` (runtime.md catalog), not `classify_leaf_image`. |
| D11 | Optimise where it matters (SLM calls, photo size, model loading, connection reuse, response compression). All JSON conversion lives in contracts plus one Cloud Bridge encoder, so the format can change in one place. |

### Disease agent

| # | Decision |
|---|---|
| D12 | Neither disease operation calls a language model. Pipelines are fixed code. |
| D13 | Phase 1 uses a publicly available CNN trained on PlantVillage, converted to LiteRT (TensorFlow Lite) and quantised to int8. Milestone M07 selects it. Training an own model is phase 2 (M21). The model sits behind the `LeafImageAnalyzer` port so it can be replaced without changes elsewhere. |
| D14 | One model for all three crops. At run time only the requested crop's classes are scored (mask, then renormalise). |
| D15 | Supported crops: `tomato`, `potato`, `capsicum`. 15 visual classes (PlantVillage labels mapped in the ontology); the other diseases are lookup-only. |
| D16 | Scores are ranking values until calibration is measured. Gate thresholds are placeholders flagged `calibrated: false` in configuration. No `calibrationId` until then. |
| D17 | A top class that is a healthy class gives `gate: accepted` with a healthy candidate and no disease guidance. A top class marked `is_pest_not_disease` (Tomato spider mites) sets `pestSuspected: true` and adds a gap pointing to pest analysis. |
| D18 | **Replaced by [ADR 0017](0017-doses-on-the-phone.md).** The disease knowledge pack is built from the cloud repository's `disease_agent/data/ontology/diseases.yaml` and `data/knowledge/chunks.jsonl`, **excluding every `chemical_control` passage** (regulated advice stays off the phone). The ontology lives in the pack and is the join between classifier labels and text. |
| D19 | `disease.identify` returns symptoms, conditions, prevention and cultural control passages for an accepted disease. For `uncertain`, it returns the ontology's written distinction between the top two candidates when one exists. `disease.lookup` takes an optional `aspect` input. |
| D20 | `symptomIds` stays an empty list in phase 1; nothing on the phone extracts symptoms from text. |
| D21 | Pack building and model tooling are Python (3.11+) under `knowledge_packs/tools/` and `ml/`. The app-side code is Dart. |
| D22 | Reference guidance evidence uses `freshness: dated` with `retrievedAt` set to the source snapshot date. It is never labelled `current`. |

## Resolved conflicts

Methodology section numbers refer to the [edge-cloud methodology](../research/edge-cloud-methodology.md). Where the status names someone, team confirmation is still needed.

| # | Conflict | Resolution | Status |
|---|---|---|---|
| C1 | Methodology B8.7 allows cloud escalation inside a Mobile turn; the placement and executor guides keep Mobile local. | D9. | Decided |
| C2 | Methodology N_max = 10; [plan.schema.json](../contracts/plan.schema.json) allows 8 tasks. | Use 8; placement reads the limit from configuration. | **Confirm with plan-validation owner** |
| C3 | Methodology B2 names the operation `classify_leaf_image`. | D10. | Decided |
| C4 | Methodology B2 puts measured and tuned values in the Registry record; the [agent runtime guide](../../packages/croptimum_agent_runtime/README.md) keeps measured profiles out. | Registration: identity, operation, site, lane, required models and packs, profile key. Placement config: criticality, quality floor, escalation, freshness. Profile store: measured costs and quality priors. | Decided |
| C5 | REPO_STRUCTURE gives the agent runtime the worker contract, but `croptimum_cloud_bridge` may import only contracts and must implement a worker proxy. | `AgentWorker`, capability and availability types live in `croptimum_contracts`; the Registry implementation in `croptimum_agent_runtime`. | **Team acknowledgement in M01 review** |
| C6 | Methodology B1 places the Mode Resolver in an app module; the orchestration guide owns it. | `croptimum_orchestration/lib/src/placement/mode/`; the Chat Repository calls it. | Decided |
| C7 | Methodology B1/B2 use SQLite for decision log, profiles and budget queues. | D4 for logs; profiles and queues in small JSON files behind interfaces. | Decided |
| C8 | policies.md: no preference defaults to Mobile; methodology Auto prefers Hybrid. | Default setting is Mobile; Auto is opt-in and prefers Hybrid. | Decided |
| C9 | runtime.md gives `disease.identify` no field for the guidance it retrieves. | Add `findings` to the Disease payload. | Decided |
| C10 | **Replaced by [ADR 0017](0017-doses-on-the-phone.md).** Cloud disease results include pesticide recommendations; phone keeps them disabled. | No recommendation field on mobile; D18 excludes `chemical_control`; the bridge drops them. | Decided |
| C11 | Escalation needs calibrated confidence; AGENTS.md forbids treating raw scores as probabilities. | D16; escalation disabled until calibration. | Decided |
| C12 | Repository history uses `core: …` commits; CONTRIBUTING.md specifies `type(scope): summary`. | Follow CONTRIBUTING.md. | Decided |
| C13 | Methodology B1 and policies.md list different resource-snapshot fields. | Methodology B1 fields, all nullable, plus `takenAt`. | **Confirm with Resource Monitor owner** |
| C14 | LiteRT on Android needs a Flutter plugin, but `croptimum_local_ai` is a plain Dart package and AGENTS.md keeps Flutter UI out of packages. | `croptimum_local_ai` may depend on the Flutter SDK for the plugin only; no widget imports. Logic that doesn't touch the plugin stays in plain-Dart files with an `InferenceEngine` interface so it is testable with fakes. | Decided |
| C15 | [components.md](../architecture/components.md) requires reviewed, redistribution-cleared sources and signed pack manifests; the cloud passages have `reviewed_by: null`, and the text comes from doa.gov.lk. | Build reads the cloud data from a path given on the command line; nothing from it is committed until rights are confirmed. Manifests carry hashes in phase 1; signing is added before release. Packs record `reviewStatus: unreviewed`. | **Confirm rights with supervisor or team** |
| C16 | PlantVillage images are lab photos; a public model's reported accuracy will not hold for field photos. | Phase 1 accuracy is indicative only; no research claims about classifier quality until M21. | Decided |

## Alternatives considered

| Alternative | Outcome |
|---|---|
| Cloud escalation inside a Mobile turn (methodology B8 item 7). | Rejected by D9, so that a Mobile turn stays on the phone. |
| `classify_leaf_image` as the operation name (methodology B2). | Rejected by D10 in favour of the runtime.md catalog. |
| SQLite for the decision log, profiles and budget queues (methodology B1/B2). | Deferred by D4 and C7; the interfaces allow it later. |
| Training an own classifier in phase 1. | Deferred to M21 by D13. |
| Generated JSON serialisation code. | Rejected by D3. |

## Consequences and review triggers

- Phase 1 runs locally only: the Mode Resolver returns Mobile with reason codes, and the placement cloud gates reject cloud options.
- The phone gives no pesticide recommendations (C10, D18). Replaced by [ADR 0017](0017-doses-on-the-phone.md).
- Escalation stays disabled and classifier accuracy stays indicative until calibration and field-representative data exist (C11, C16).
- Contract changes need matching hand-written encoder, decoder, fixture and test changes (D3).

Revisit:

| Decision | Trigger |
|---|---|
| D3 | Hand-written JSON keeps causing decode defects. |
| D4 | On-device log queries become necessary. |
| D9 | The team wants Mobile turns to escalate. |
| D13 | M21 replaces the public model. |
| D16 | Calibration is measured (M22). |
| D18, C15 | Rights to ship the DOA-derived text are settled. |

Record a later change to any of these as a superseding decision.
