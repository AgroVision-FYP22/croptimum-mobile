# Implementation plan: Disease agent, Agent Registry, Mode Resolver, Placement Policy and Cloud Bridge

**Status:** working plan, 14 December 2026. The milestone index (section 6) shows what is implemented; update it as milestones land.

This plan covers one contributor's assigned components. It builds the mobile system first, designed so the cloud can be added later without rework, and records data from the first run so placement weights can be tuned in a replay simulator.

## How to use this plan

| File | Read it when |
|---|---|
| This README | Always first: scope, decisions, conflicts, milestone order and working rules |
| [conventions.md](conventions.md) | Before writing any code: layout, JSON decoding, errors, async, tests, logging |
| `milestones/Mxx-*.md` | The one milestone you are implementing or reviewing |
| [Edge-cloud methodology](../../research/edge-cloud-methodology.md) | Mode Resolver and Placement milestones. Section numbers such as A6 or B2 refer to it |
| [AGENTS.md](../../../AGENTS.md) | Always. It overrides this plan where they disagree |

Rules for implementation sessions:

1. Implement exactly one milestone. Don't start the next one.
2. Read the documents the milestone lists before writing code.
3. If the milestone spec, this README, conventions.md and AGENTS.md don't settle a question, **stop and ask**. Don't invent a rule. Note the answer in the milestone file.
4. Meet the definition of done in section 8 before declaring the milestone finished.

## 1. Scope and ownership

| Component | Location | Phase |
|---|---|---|
| Shared contracts these components need | `packages/croptimum_contracts` | 1 |
| Agent Registry | `packages/croptimum_agent_runtime` | 1 |
| Disease knowledge pack: inputs and build tool | `knowledge_packs/` | 1 |
| Disease pack reader and retrieval | `packages/croptimum_knowledge` | 1 |
| Disease image classifier: public model now, own model later | `ml/disease_classifier/` | 1, then 2 |
| On-device vision runtime for the classifier | `packages/croptimum_local_ai/lib/src/vision/` | 1 |
| Disease agent: `disease.lookup`, `disease.identify` | `packages/croptimum_agents/lib/src/disease/` | 1 |
| Execution Mode Resolver | `packages/croptimum_orchestration/lib/src/placement/mode/` | 1 |
| Placement Policy, estimates, budgets, decision logging | `packages/croptimum_orchestration/lib/src/placement/` | 1 |
| Replay simulator and shared test vectors | `evaluation/` | 1 |
| Cloud Bridge | `packages/croptimum_cloud_bridge` | 2 |
| Escalation, data collection, own-model training, calibration, bandit | several | 2 |

**Owned by teammates, used through interfaces or fakes:** Workflow Executor, Dependency Engine, Planner, plan validation, Blackboard, Resource Monitor (`croptimum_device_runtime`), the SLM host and KV cache (`croptimum_local_ai/lib/src/slm/`, `kv_cache/`), knowledge packs for other agents, Synthesis and Judge.

**Out of scope for this repository:** cloud server code. The single-task endpoint is built by the backend team in `product-agrovision`.

## 2. Settled decisions

Milestone M00 records these in `docs/decisions/0002-…` for team review.

### Contracts, data and logging

| # | Decision |
|---|---|
| D1 | Inside the app, packages pass Dart objects. JSON is used only where data leaves the running app: cloud messages, log files, test fixtures and the simulator. |
| D2 | JSON field names are `camelCase`. Enum values on the wire are `snake_case` strings (`out_of_scope`, `rate_limited`), as in [runtime.md](../../contracts/runtime.md). |
| D3 | `toJson` / `fromJson` are hand-written, no code generation. Decoders are strict (see conventions.md). Absent optional fields are omitted, never written as `null`. |
| D4 | Logs are JSON Lines: one object per line, one file per run, behind an interface so SQLite can replace the writer later. |
| D5 | Log units are whole numbers: milliseconds, bytes, millijoules; rates are bytes per second. The simulator converts to s, KB, J. Ratios from 0 to 1 (`batteryLevel`, `failureRate`) stay decimals, the one exception. |
| D6 | Turn, attempt and request IDs are random UUID v4 strings. Task IDs are `t1`, `t2`… Timestamps are UTC RFC 3339 with milliseconds. Durations use a monotonic clock. |
| D7 | Contracts start minimal: only fields the components in this plan need. Input digests and read versions from runtime.md are added when the Executor needs them. |
| D8 | The owner of this plan drafts the shared contracts; the team reviews them before other packages depend on them. |
| D9 | A Mobile-mode turn never uses the cloud. A weak local result is marked uncertain and the app may offer a new Hybrid turn. Overrides methodology B8 item 7. |
| D10 | Operation names: `disease.identify`, `disease.lookup` (runtime.md catalog), not `classify_leaf_image`. |
| D11 | Optimise where it matters (SLM calls, photo size, model loading, connection reuse, response compression). All JSON conversion lives in contracts plus one Cloud Bridge encoder, so the format can change in one place. |

### Disease agent

| # | Decision |
|---|---|
| D12 | Neither disease operation calls a language model. Pipelines are fixed code. |
| D13 | Phase 1 uses a **publicly available CNN trained on PlantVillage**, converted to LiteRT (TensorFlow Lite) and quantised to int8. M07 selects it. Training an own model is phase 2 (M21). The model sits behind the `LeafImageAnalyzer` port so it can be replaced without changes elsewhere. |
| D14 | One model for all three crops. At run time only the requested crop's classes are scored (mask, then renormalise). |
| D15 | Supported crops: `tomato`, `potato`, `capsicum`. 15 visual classes (PlantVillage labels mapped in the ontology); the other diseases are lookup-only. |
| D16 | Scores are ranking values until calibration is measured. Gate thresholds are placeholders flagged `calibrated: false` in configuration. No `calibrationId` until then. |
| D17 | A top class that is a healthy class gives `gate: accepted` with a healthy candidate and no disease guidance. A top class marked `is_pest_not_disease` (Tomato spider mites) sets `pestSuspected: true` and adds a gap pointing to pest analysis. |
| D18 | The disease knowledge pack is built from the cloud repo's `disease_agent/data/ontology/diseases.yaml` and `data/knowledge/chunks.jsonl`, **excluding every `chemical_control` passage** (regulated advice stays off the phone). The ontology lives in the pack and is the join between classifier labels and text. |
| D19 | `disease.identify` returns symptoms, conditions, prevention and cultural control passages for an accepted disease. For `uncertain`, it returns the ontology's written distinction between the top two candidates when one exists. `disease.lookup` takes an optional `aspect` input. |
| D20 | `symptomIds` stays an empty list in phase 1; nothing on the phone extracts symptoms from text. |
| D21 | Pack building and model tooling are Python (3.11+) under `knowledge_packs/tools/` and `ml/`. The app-side code is Dart. |
| D22 | Reference guidance evidence uses `freshness: dated` with `retrievedAt` set to the source snapshot date. It is never labelled `current`. |

## 3. Conflicts found and their resolutions

| # | Conflict | Resolution | Status |
|---|---|---|---|
| C1 | Methodology B8.7 allows cloud escalation inside a Mobile turn; the placement and executor guides keep Mobile local. | D9. | Decided |
| C2 | Methodology N_max = 10; [plan.schema.json](../../contracts/plan.schema.json) allows 8 tasks. | Use 8; placement reads the limit from configuration. | Confirm with plan-validation owner |
| C3 | Methodology B2 names the operation `classify_leaf_image`. | D10. | Decided |
| C4 | Methodology B2 puts measured and tuned values in the Registry record; the [agent runtime guide](../../../packages/croptimum_agent_runtime/README.md) keeps measured profiles out. | Registration: identity, operation, site, lane, required models and packs, profile key. Placement config: criticality, quality floor, escalation, freshness. Profile store: measured costs and quality priors. | Decided |
| C5 | REPO_STRUCTURE gives the agent runtime the worker contract, but `croptimum_cloud_bridge` may import only contracts and must implement a worker proxy. | `AgentWorker`, capability and availability types live in `croptimum_contracts`; the Registry implementation in `croptimum_agent_runtime`. | Team acknowledgement in M01 review |
| C6 | Methodology B1 places the Mode Resolver in an app module; the orchestration guide owns it. | `croptimum_orchestration/lib/src/placement/mode/`; the Chat Repository calls it. | Decided |
| C7 | Methodology B1/B2 use SQLite for decision log, profiles and budget queues. | D4 for logs; profiles and queues in small JSON files behind interfaces. | Decided |
| C8 | policies.md: no preference defaults to Mobile; methodology Auto prefers Hybrid. | Default setting is Mobile; Auto is opt-in and prefers Hybrid. | Decided |
| C9 | runtime.md gives `disease.identify` no field for the guidance it retrieves. | Add `findings` to the Disease payload. | Decided |
| C10 | Cloud disease results include pesticide recommendations; phone keeps them disabled. | No recommendation field on mobile; D18 excludes `chemical_control`; the bridge drops them. | Decided |
| C11 | Escalation needs calibrated confidence; AGENTS.md forbids treating raw scores as probabilities. | D16; escalation disabled until calibration. | Decided |
| C12 | Repo history uses `core: …` commits; CONTRIBUTING.md specifies `type(scope): summary`. | Follow CONTRIBUTING.md (section 8). | Decided |
| C13 | Methodology B1 and policies.md list different resource-snapshot fields. | Methodology B1 fields, all nullable, plus `takenAt`. | Confirm with Resource Monitor owner |
| C14 | LiteRT on Android needs a Flutter plugin, but `croptimum_local_ai` is a plain Dart package and AGENTS.md keeps Flutter UI out of packages. | `croptimum_local_ai` may depend on the Flutter SDK for the plugin only; no widget imports. Logic that doesn't touch the plugin stays in plain-Dart files with an `InferenceEngine` interface so it is testable with fakes. | Decided; mention in ADR |
| C15 | [components.md](../../architecture/components.md) requires reviewed, redistribution-cleared sources and signed pack manifests; the cloud passages have `reviewed_by: null`, and the text comes from doa.gov.lk. | Build reads the cloud data from a path given on the command line; nothing from it is committed until rights are confirmed. Manifests carry hashes in phase 1; signing is added before release. Packs record `reviewStatus: unreviewed`. | Rights: confirm with supervisor or team |
| C16 | PlantVillage images are lab photos; a public model's reported accuracy will not hold for field photos. | Phase 1 accuracy is indicative only; no research claims about classifier quality until M21. | Decided |

## 4. Design for the cloud now

- `ExecutionSite { local, cloud }` exists from M01; phase 1 registers only local implementations.
- Every request and result carries turn, revision, task, attempt and request IDs.
- Every contract type round-trips through JSON.
- Every Registry entry has a site. Placement gates include the cloud gates of A6.2; in phase 1 the gateway capability is false, so they reject cloud options.
- The Mode Resolver implements all of A5. In phase 1 it returns Mobile with reason codes because Cloud and Hybrid are infeasible.
- Decision logs record everything the simulator needs for both sites from the first run.

## 5. Visual classes (from the cloud ontology)

| Crop | `disease_id` with a visual class | PlantVillage label |
|---|---|---|
| potato | `POT_EARLY_BLIGHT`, `POT_LATE_BLIGHT`, `POT_HEALTHY` | `Potato___Early_blight`, `Potato___Late_blight`, `Potato___healthy` |
| tomato | `TOM_BACTERIAL_SPOT`, `TOM_EARLY_BLIGHT`, `TOM_LATE_BLIGHT`, `TOM_LEAF_MOLD`, `TOM_SEPTORIA_LEAF_SPOT`, `TOM_SPIDER_MITES` (pest), `TOM_TARGET_SPOT`, `TOM_TYLCV`, `TOM_MOSAIC_VIRUS`, tomato healthy | `Tomato___…` labels as in `diseases.yaml` |
| capsicum | `CAP_BACTERIAL_SPOT`, `CAP_HEALTHY` | `Pepper,_bell___Bacterial_spot`, `Pepper,_bell___healthy` |

M04 takes the authoritative list from `diseases.yaml`; this table is a summary.

## 6. Milestone index

Specs marked **detailed** are ready to implement. Specs marked **outline** must be expanded by a planning session (section 8) before implementation, because they depend on what earlier milestones produce.

### Phase 1: mobile system

| ID | Milestone | Location | Depends on | Spec | Status |
|---|---|---|---|---|---|
| M00 | Toolchain, ignore rules, decision record | repo | none | [detailed](milestones/M00-setup.md) | done |
| M01 | Core task contracts | contracts | M00 | [detailed](milestones/M01-core-contracts.md) | done |
| M02 | Agent Registry | agent_runtime | M01 | [detailed](milestones/M02-agent-registry.md) | done |
| M03 | Disease contracts and ports | contracts | M01 | [detailed](milestones/M03-disease-contracts.md) | done |
| M04 | Disease knowledge pack build | knowledge_packs (Python) | M00 | [detailed](milestones/M04-disease-pack-build.md) | done |
| M05 | Disease pack reader and retrieval | knowledge | M03, M04 | [detailed](milestones/M05-disease-knowledge.md) | done |
| M06 | `disease.lookup` worker | agents | M02, M03 (M05 for the real adapter test) | [detailed](milestones/M06-disease-lookup.md) | done |
| M07 | Public model selection and conversion | ml (Python) | M00 | [detailed](milestones/M07-public-model.md) | done |
| M08 | Vision runtime | local_ai | M03, M07 | [detailed](milestones/M08-vision-runtime.md) | done |
| M09 | `disease.identify` worker | agents | M06, M08 (fakes allow starting after M06) | [detailed](milestones/M09-disease-identify.md) | done |
| M10 | Resource types and Mode Resolver | contracts, orchestration | M01 | [detailed](milestones/M10-mode-resolver.md) | done |
| M11 | Placement foundations and logging | orchestration | M02, M10 | [detailed](milestones/M11-placement-foundations.md) | done |
| M12 | Cost estimates and profile store | orchestration | M11 | [outline](milestones/M12-M16-outlines.md#m12) | not started |
| M13 | Lookahead search | orchestration, evaluation | M12 | [outline](milestones/M12-M16-outlines.md#m13) | not started |
| M14 | Budget manager | orchestration | M11 | [outline](milestones/M12-M16-outlines.md#m14) | not started |
| M15 | Replay simulator | evaluation (Python) | M11 (M13 for parity) | [outline](milestones/M12-M16-outlines.md#m15) | not started |
| M16 | App wiring and on-device profiling | apps/mobile | M09, M11, teammates' executor | [outline](milestones/M12-M16-outlines.md#m16) | not started |

M04 and M07 are Python and touch no Dart package; a session for one of them can run at the same time as a Dart milestone, since their files don't overlap. Their commits then interleave on the branch, so review them by path (e.g. `git log <tag>..HEAD -- knowledge_packs/`) and tag a milestone only when its own commits are reviewed. M07 is the longest task in phase 1, so start it early.

### Phase 2: cloud and model quality (outline only)

| ID | Milestone | Depends on |
|---|---|---|
| M17 | Cloud Bridge for Cloud mode: auth, whole-turn chat, WebSocket progress, reconnect handling | Existing backend routes |
| M18 | Cloud Bridge for Hybrid: single-task submit, status lookup, photo upload with resize and metadata removal, error mapping, remote worker proxy, result mapping, cloud gates enabled | Backend single-task endpoint |
| M19 | Escalation cascade (A6.5), Hybrid only | M22 calibration |
| M20 | Data collection: every dataset query with each task on both sites, per phone and network profile | M16, M18, dataset |
| M21 | Train own classifier on field-representative data; compare MobileNetV3-Small and EfficientNet-Lite0; replace the public model | Dataset |
| M22 | Calibration, tuning on the validation split, contextual bandit (A7), evaluation on the test split, live confirmation | M20, M21 |

## 7. Cloud checklist (phase 2)

**Ask the backend team for**
1. A single-task endpoint: one operation per request, request-ID deduplication, status lookup by request ID, best-effort cancel.
2. Photo upload for delegated tasks returning a short-lived handle.
3. A capability list of supported operations and versions.
4. Server processing time in each task response.
5. Gzip compression of responses (`GZipMiddleware`; not enabled today).
6. Citations in chat responses (currently dropped).
7. `disease.identify` among the first supported operations.
8. Shared JSON fixtures both repositories test against.

**Mapping in the Cloud Bridge**
9. Cloud `DiseasePayload` → mobile `Disease`: `confident / hedged / abstained` → `accepted / uncertain / out_of_scope`; `snake_case` → `camelCase`; drop `doa_recommendations` and `tool_trace`.
10. Reject unknown fields, mismatched correlation, wrong site or model identity.

**Bridge behaviour**
11. Typed outcomes for timeout, network, auth, rate limiting and server errors.
12. A late cloud result after a local fallback started: the first valid committed result wins.
13. Reuse one HTTPS connection.

**Privacy and research**
14. Decide per data class (photo, location, history) what may leave the phone; strip photo metadata; no chat history by default.
15. Network profiles; `/health` for link probes; compare cloud CLIP retrieval with the mobile classifier on the same photos.

## 8. Working method

### Sessions

- All milestones are implemented on one branch, `feat/placement-and-disease-agent`. Don't create other branches.
- One milestone per implementation session. Each milestone ends with its own commits and a local tag `mNN-done` (e.g. `m01-done`) added after its review fixes, so a review can see exactly that milestone's changes.
- **Before an outline milestone:** run a planning session (plan mode) that expands the outline into a detailed spec in the same format as the detailed ones, using what earlier milestones actually built. Review and commit the spec before implementing.
- **Implementation prompt:** *"Implement milestone Mxx from `docs/plans/placement-and-disease-agent/`. Read the README, conventions.md and the milestone spec first, then the documents it lists. Start in plan mode and show me the files and tests you will write."*
- **Review prompt (Opus):** *"Review the commits for milestone Mxx on the current branch (`git log <previous mNN-done tag>..HEAD`; for M00, the commits after the plan commit) against the spec for Mxx in `docs/plans/placement-and-disease-agent/`, conventions.md and AGENTS.md. Check every acceptance criterion and reviewer note, failure-path tests, package import rules, strict JSON decoding, and that no language model is used where AGENTS.md section 5 forbids it. Report findings; don't fix them."*
- After review fixes, update the milestone's status in section 6, note any decisions made during the milestone at the end of its spec, commit, and add the `mNN-done` tag.

### Definition of done

- `dart format .` leaves no changes; `dart analyze` (or `flutter analyze` for Flutter packages) reports nothing; tests pass in every touched package. Python: `pytest` passes and `ruff check` is clean.
- Every acceptance criterion in the milestone spec is met; failure paths are tested.
- Package imports follow [components.md](../../architecture/components.md): `agents` and `orchestration` may import `agent_runtime` and `contracts`; `local_ai`, `knowledge`, `device_runtime` and `cloud_bridge` import only `contracts`; only the app imports everything.
- The touched package's README says what is implemented and what is still planned.
- No secrets, model weights, datasets, generated packs or log files are committed.

### Commits and branches

- Branch: `feat/placement-and-disease-agent` for all milestones (renamed from `docs/placement-plan`). Branch prefixes follow [CONTRIBUTING.md](../../../CONTRIBUTING.md) if a separate branch is ever needed.
- Messages: `type(scope): summary`, imperative, at most 72 characters, e.g. `feat(agent_runtime): reject duplicate implementation registrations`.
  - Types: `feat`, `fix`, `test`, `docs`, `refactor`, `chore`.
  - Scopes: `contracts`, `agent_runtime`, `agents`, `knowledge`, `local_ai`, `orchestration`, `cloud_bridge`, `mobile`, `ml`, `knowledge_packs`, `evaluation`, `docs`.
- Subject line only; no commit body.
- Keep unrelated changes in separate commits. Tests may share a commit with the code they cover.
- **No `Co-Authored-By` trailers and no "Generated with" lines.**
- Don't push or open a PR unless asked.

## 9. Team coordination

| Item | With | Needed by |
|---|---|---|
| Review core contracts (D8, C5) | Whole team | M01 merge |
| Rights to ship the DOA-derived text (C15) | Supervisor or team | Before committing pack inputs or shipping a pack |
| Maximum tasks per plan (C2) | Plan-validation owner | M11 |
| Resource snapshot fields (C13) | Resource Monitor owner | M10 |
| Task-graph view and where placement is called | Executor and Dependency Engine owners | M11 |
| `task_outcome` telemetry calls | Executor owner | M11 |
| Single-task endpoint and section 7 checklist | Backend team | M18 |
| Query dataset with reference answers; 2–3 test phones | Research team | M20 |
