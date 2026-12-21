# Plan • Offline soil agent

Decision record: [ADR 0007](../../decisions/0007-offline-soil-agent.md). Scope for this branch: the agent and its packs through the normal add-an-agent path ([guide](../../guides/adding-an-agent.md)). No change to turn inputs or the Planner. English wording first; the Sinhala and Tamil catalogs carry English text marked unreviewed until translated.

## Milestones

| # | What | Where | Done when | Status |
|---|---|---|---|---|
| S0 | ADR and this plan | `docs/` | Reviewed | Written, awaiting review |
| S1 | Pack builders, schemas, source list, selection file, tests | `knowledge_packs/` | `pytest` and `ruff` pass; both packs build from the cloud files | Done |
| S2 | Soil port and value types | `croptimum_contracts` | Contract tests pass | Done |
| S3 | Pack readers | `croptimum_knowledge/lib/src/soil/` | Reader tests pass on a fixture pack | Done |
| S4 | Domain rules: crop names, variant choice, unit conversion, texture class, lime | `croptimum_agents/lib/src/soil/` | Unit tests pass | Done |
| S5 | Runner for the four operations, codecs | same | Failure paths tested | Done |
| S6 | Renderer, catalogs, payload view, registration, conformance | same | Conformance kit passes for each operation | Done; also passes the real synthesizer and Judge |
| S7 | App wiring: open the packs from app storage, gate on availability | `apps/mobile` | App builds; agent absent when packs are missing | Done; pack delivery is follow-up |

## Data sources (from `product-agrovision`)

| Input | Path under `agentic-engine/` | Pack |
|---|---|---|
| Crop fertilizer pages | `src/agents/workers/soil_agent/data/knowledge_base/07-*` | knowledge |
| Paddy matrix (RRDI 2013) | `…/01-soil-testing-fertilizer-recommendation/paddy_fertilizer_recommendation_2013_matrix.md` | knowledge |
| Lime table | `…/09-nutrient-deficiency-diagnosis-liming/lime_dolomite_requirement_by_soil_ph.md` | knowledge |
| Every knowledge-base page | `…/knowledge_base/**.md` | knowledge (passages) |
| Soil rasters | `.local-soil-data/<property>/SL1..SL5.tif` | map |
| Agro-ecological zones | `.local-soil-data/sri_lanka_agro_eco_wgs84.geojson` | map |

## Rules the code keeps

- Amounts come only from table cells copied by the build. The selection file says what a table means; it holds no numbers.
- A missing value stays missing: "not applied" is its own state, never zero.
- Integers only in payloads: kg/ha whole, per-acre and area totals in tenths, map values scaled as in the pack.
- A variant is chosen only from facts the request carries. Otherwise the candidates are listed or the gap is named.
- Every result cites its DOA page or map cell and states the snapshot date.

## Measuring

The English slice of the evaluation kit (`script == "english"`) is the yardstick. Do not tune on its dev items; use them only to report.
