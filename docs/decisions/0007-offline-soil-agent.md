# ADR 0007 • An offline, deterministic soil agent with cited fertilizer amounts

**Proposed · 22 December 2026**

## Context

The cloud soil agent (`product-agrovision/agentic-engine`, `soil_agent`) answers from soil rasters, an agro-ecological zone map and a curated knowledge base of Department of Agriculture (DOA) pages. Most farmer soil questions in the evaluation set are fertilizer-table questions: which fertilizer, how much, when, for a crop under a given zone, water regime or variety. About a sixth need the soil map, and the rest are soil-test interpretation, liming and general practice.

On the phone there is no language model after planning ([AGENTS.md](../../AGENTS.md) §5). The adding-an-agent guide also says "pesticide and dosage text is not allowed yet", because the Judge had no rules for it.

## Decision

1. **Add a soil agent with four operations**, all deterministic and offline:

   | Operation | Inputs (type) | Answers |
   |---|---|---|
   | `soil.fertilizer` | `crop` (Crop, required), `location` (Location), `area` (Area), `conditions` (FertilizerConditions) | The DOA schedule for the crop, with the variant chosen from zone, water regime, district and variety age |
   | `soil.profile` | `location` (Location, required), `crop` (Crop) | Soil at the place: texture, pH, organic carbon, water holding, zone and the crop's pH range |
   | `soil.test` | `crop` (Crop, required), `test` (SoilTestValues, required) | The farmer's own soil test against the crop's range, and the lime requirement |
   | `soil.guidance` | `question` (Question, required), `crop` (Crop) | Cited passages from the soil knowledge base, found by full-text search |

2. **Two offline packs**, built by `knowledge_packs/tools` from the cloud repository's files:
   - `soil_knowledge.sqlite`: fertilizer schedules, crop soil requirements, lime table, passages and an FTS5 index. Small, and updated when the knowledge base changes.
   - `soil_map.sqlite`: one row per 1 km grid cell of the national soil database (9 properties × 5 depths as scaled integers) and the agro-ecological zones. Larger, and rarely updated.

3. **Fertilizer amounts are allowed, under four rules.** This is an exception to the "no dosage text" rule in the guide, for chemical fertilizer only. Pesticide rates stay excluded.
   - **Verbatim.** Every amount is copied by the build tool from a cell of a DOA table. A hand-written selection file says which table means what, but it holds no numbers. The build fails if a selected cell is not a number or a "not applied" mark.
   - **Bound.** Every amount in an answer is a `BoundValue` that the Judge checks exactly against the payload (rule GRD-03), and it cites the DOA page as evidence.
   - **Derived numbers are labelled.** Per-acre amounts and totals for the farmer's area are computed from the table value and shown as approximate. The table value is always shown with them.
   - **Caveated.** Each schedule carries the source, its snapshot date and a line telling the farmer to confirm with their Agriculture Instructor.
   No language model produces, changes or chooses an amount.

4. **Ambiguity is not guessed away.** If zone, water regime, district, variety age, growth habit or cropping system leaves more than one table variant, the agent does not print several schedules. It returns a partial result that lists the candidate tables by label (at most six, with the condition that tells same-named tables apart) and a limitation naming what the farmer can say to pick one. Printing every candidate's amounts would break the answer size limits (12 claims, 1,200 characters per task) and invite the farmer to pick the wrong one.

## Alternatives considered

| Alternative | Outcome |
|---|---|
| Passages only, no structured amounts | Rejected. Most soil questions ask "how much", and a passage cannot be converted to the farmer's area or checked number by number. |
| Parse every markdown table generically | Rejected. The tables come in five shapes (stage rows, fertilizer rows, grams per plant, the paddy matrix, plantation tables). A generic parser would guess meaning; a selection file states it once and is reviewable. |
| Bundle the cloud's raster files | Rejected. A sparse integer grid with the same cells is 8.1 MB on disk (2.3 MB gzip-compressed for download) and needs no raster library on the phone. |
| One pack for everything | Rejected. The map is ten times larger and changes far less often than the fertilizer text; separate packs keep updates small. |

## Consequences

- The Judge's existing grounding rules carry the dosage check. A dedicated dosage rule (for example, an amount must never appear without its caveat) is follow-up work.
- The message reader of [ADR 0010](0010-message-reader.md) fills the crop, area, conditions and soil test. An input the message does not give is absent, and the agent says what it would need.
- Redistribution rights for the DOA text and the soil database are unconfirmed, as for the disease pack. Packs and inputs are not committed and are not shipped until the rights are confirmed.
- Plantation crops (tea, rubber, coconut) are served as passages, not as structured schedules, until their tables are modelled.

## Implementation notes (22 December 2026)

Decisions taken while building, recorded here so they are not mistaken for accidents:

- **Schedules are facts, not advice.** A DOA table is worded as a `fact` claim that cites the table. The freshness policy treats a document with no validity date as `unknown`, and `unknown` evidence can never support `advice` (rule FRS-04). Calling a copied table a fact is also the honest description: the agent reports what the page says.
- **The soil map is model evidence.** Map values are `EvidenceKind.model` with uncertainty `modelled_1km_grid`, and every map answer says they are modelled values for a 1 km square, not a test of the field.
- **The farmer's own test is user evidence.** `soil.test` records the test values as `EvidenceKind.user`, so the answer separates what the farmer said from what the guides say.
- **The lime table is international.** The only numeric lime table in the knowledge base is FAO Bulletin 16, Table 38 (kg/ha of agricultural lime to raise the top 15 cm to about pH 6.5). The answer says so, shows rows without interpolating, and says to split large amounts.
- **Zone from the map, facts from the farmer.** A field location narrows paddy tables to the zone of its map cell; any fact the farmer states wins over the map.
- **Packs are read, not bundled.** The app opens the packs from `<documents>/packs/soil` and `<documents>/packs/soil_map`, each checked against its manifest. Missing packs leave the agent out; a pack that fails its checks is left out and its reason logged. Delivering the packs (bundle or download) waits for the redistribution question above.

## Open items

- **Pack delivery.** Nothing puts the packs on a phone yet; they are copied in by hand.
- **Analyst notes.** Some crop pages hold notes written for the authors of the knowledge base, and an answer can quote one. Clean the pages or let the builder skip those sections.
- **Definitions.** The search is weak for questions such as "what is CEC".
- **Dosage rule.** The Judge has no rule of its own that an amount never appears without its warning.
- **Sinhala and Tamil.** Those catalogs still hold English text.

Revisit when a reviewer finds a table whose meaning the selection file cannot express.
