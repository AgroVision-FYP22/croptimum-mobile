# Soil agent: implementation report

**Branch:** `feat/soil-agent` (worktree `.claude/worktrees/soil-agent`), 10 local commits, nothing pushed.
**Date:** 22 December 2026.

This report explains what was built, how it works and how it was checked. It assumes no prior knowledge of the code. Every example answer below is real output from the agent running on the real offline packs.

---

## 1. The short version

The phone can now answer soil questions **without the internet and without a language model**. The soil agent does four things:

| Operation | Farmer question it answers | Example |
|---|---|---|
| `soil.fertilizer` | "How much fertilizer for my crop?" | "How much fertilizer for 1 acre of okra?" |
| `soil.profile` | "What is my soil like?" | "What is the soil like in my field in Nuwara Eliya?" |
| `soil.test` | "My soil test says pH 5.2. What should I do?" | "pH 5.2, loam, growing tomato" |
| `soil.guidance` | Any other soil question | "How do I add organic matter to my soil?" |

It answers from two files stored on the phone, called **packs**:

| Pack | What is inside | Size on phone | Size to download (compressed) |
|---|---|---|---|
| Soil knowledge | 24 crops, 99 other crop names ("rice" → paddy), 37 Department of Agriculture (DOA) fertilizer tables, 21 lime table rows, 682 text passages with a search index | 1.1 MB | 0.4 MB |
| Soil map | 61,213 squares of about 1 km × 1 km covering Sri Lanka, each with 9 soil properties at 5 depths, plus the agro-ecological zone | 8.1 MB | 2.3 MB |

Every number in an answer is **copied** from a DOA table or the soil map, or **worked out** from one by a fixed rule (for example "multiply by your field size"). Nothing is invented. Every answer is checked by the existing **Judge** before the farmer sees it, and all 7 real-pack test answers pass.

---

## 2. Words used in this report

| Word | Meaning |
|---|---|
| **Agent** | One specialist, like the weather agent or the pest agent. It receives a task, does it, and returns a typed result. |
| **Operation** | One kind of task an agent can do, such as `soil.fertilizer`. The Planner chooses operations. |
| **Planner** | The step that turns the farmer's question into a list of tasks. Today on the phone it is the *keyword plan* (no model). |
| **Blackboard** | The shared store where every task result is kept for the current question. |
| **Payload** | The typed data an agent returns (here, a `SoilFinding`). Never prose. |
| **Renderer** | Turns a payload into sentences, using fixed sentence templates from the **catalog** (the list of approved sentences). |
| **Judge** | Checks the answer before the farmer sees it: every number must match the payload exactly, every fact must cite a source, every source must carry a caveat. It returns PASS, REVISE or ABSTAIN. |
| **Evidence** | A record of where a fact came from: which source, which page or map cell, when it was copied. |
| **Pack** | A read-only SQLite database file built on a computer and copied to the phone. |
| **Tenths** | Numbers are stored as whole numbers to avoid rounding errors: `650` tenths means 65.0. |

---

## 3. How a soil question travels through the app

```
Farmer types: "How much fertilizer for 1 acre of okra?"
      │
      ▼
1. Turn inputs   collects what is known: the question, GPS location, today's date,
                 the crop from the farm profile.
      │
      ▼
2. Planner       chooses tasks. Today: keyword plan ("fertili" is a soil keyword).
                 Output: soil.fertilizer(crop = turn crop, ...)
      │
      ▼
3. Validator     checks the plan: does the operation exist, are required inputs there?
      │
      ▼
4. Executor      runs the task on the phone → SoilTaskRunner
      │            reads the soil knowledge pack: finds "okra", its DOA table
      │            returns a SoilFinding (the payload) + evidence (the DOA page)
      ▼
5. Blackboard    stores the result
      │
      ▼
6. Synthesizer   SoilFindingRenderer turns the payload into sentences from the catalog
      │
      ▼
7. Judge         re-reads every number from the payload; checks sources and caveats
      │
      ▼
Farmer sees the answer.
```

The soil agent is steps 4 and 6 (and the checks in 7). Steps 1, 2 and 3 were **not changed**, as agreed ("Agent + packs only"). Section 9 explains what that means today.

---

## 4. What each operation does, with real answers

### 4.1 `soil.fertilizer`: fertilizer amounts for a crop

**Inputs:** crop (needed), field location, field size, conditions (zone, irrigated or rainfed, district, variety age, pole or bush type, upland or rice-based land). Only the crop is needed; the rest helps it choose.

**How it works:**
1. Find the crop by name. "tomatoes" → tomato, "rice" → paddy, "corn" → maize.
2. Load that crop's DOA tables. Okra has 1, paddy has 11 (by zone, water and variety age).
3. Keep only the tables that **do not contradict** what is known. A fact that is not known rules nothing out.
4. If exactly one table is left, copy it. If several are left, list them and say what would pick one.

**Real answer: one table, with a field size** ("How much fertilizer for 1 acre of okra?"):

```
Department of Agriculture fertilizer recommendation for Okra (All areas), in kg per hectare:
Basal fertilizer: Urea 50, TSP 195, MOP 25 (your field: about 20.2, 78.9, 10.1 kg).
Top dressing (2 weeks after planting): Urea 50, MOP 25 (your field: about 20.2, 10.1 kg).
Top dressing (5 weeks after planting): Urea 100, MOP 50 (your field: about 40.5, 20.2 kg).
Top dressing (8 weeks after planting): Urea 100, MOP 50 (your field: about 40.5, 20.2 kg).
Field amounts are worked out from your field size and rounded, so they are approximate.
Source: Okra — Fertilizer Recommendation & Soil Requirements (copied 2026-08-27). Check with your Agriculture Instructor before applying.
```

"Urea 50" is copied from the DOA table. "20.2 kg" is worked out: 50 kg/ha × 0.4047 ha (one acre) = 20.2 kg. The answer shows both, says the second is approximate, and names the source with the date it was copied.

**Real answer: several tables fit** ("What fertilizer for rice?", no location given):

```
The Department of Agriculture has different tables for Paddy: Intermediate and Dry zones, irrigated; Intermediate and Dry zones, rainfed; Wet zone, irrigated; Wet zone, rainfed.
To pick the right table, tell me your zone (wet, intermediate or dry) or field location, whether it is irrigated or rainfed or the variety age in months.
Source: RRDI 2013 Fertilizer Recommendation Matrix for Paddy (Rice) (copied 2026-08-25).
```

It does **not** guess. Printing all 11 paddy tables would be too long and would invite the farmer to use the wrong one.

**Real answer: the field location picks the zone** (rice, field in Anuradhapura, irrigated, 3.5 month variety, 1 acre). The soil map says Anuradhapura is in region DL1b (dry zone), so only the dry-zone table is left:

```
Department of Agriculture fertilizer recommendation for Paddy (Intermediate and Dry zones, irrigated), in kg per hectare:
This table is for the dry zone; your field is in region DL1b.
Basic: TSP 55, Zinc sulphate 5 (your field: about 22.3, 2 kg).
2 weeks: Urea 50 (your field: about 20.2 kg).
4 weeks: Urea 75, MOP 25 (your field: about 30.4, 10.1 kg).
6 weeks: Urea 65, MOP 35 (your field: about 26.3, 14.2 kg).
8 weeks: Urea 35 (your field: about 14.2 kg).
Field amounts are worked out from your field size and rounded, so they are approximate.
Source: RRDI 2013 Fertilizer Recommendation Matrix for Paddy (Rice) (copied 2026-08-25). Check with your Agriculture Instructor before applying.
Source: Agro-ecological regions of Sri Lanka (WGS84) (copied 2026-12-05).
```

Other cases:
- **A crop with no table** (for example cassava): it searches the guides for "Cassava fertilizer" and quotes the best passage, then says "There is no fertilizer table for Cassava in the offline guides."
- **An unknown crop with nothing in the guides:** it fails cleanly ("No soil information was found for this crop") instead of returning an empty answer.
- **Grams per plant** (banana, chilli): field totals are not worked out, because a per-plant amount cannot be multiplied by hectares.

### 4.2 `soil.profile`: what the soil is like at a place

**Inputs:** location (needed), crop (optional).

**How it works:** the location (latitude, longitude) is turned into a grid square with simple arithmetic: column = (longitude − west edge) ÷ 0.00943°, row = (north edge − latitude) ÷ 0.00943°. Then it does one database lookup. It averages the top two layers (0–5 cm and 5–15 cm), weighted by thickness, to get the topsoil value, and turns numbers into words with the same bands the cloud agent uses.

**Real answer** (field in Nuwara Eliya, growing potato):

```
Your field is in agro-ecological region WU3 (wet zone, up country). Main soils: Red Yellow Podzolic soils with prominent A1 horizon & Red Yellow Podzolic soils with dard B horizon.
Typical yearly rainfall for this region: 1800 mm.
Topsoil pH (0–15 cm): 5.29, strongly acidic.
Texture: sandy clay loam (27.5% clay, 49.8% sand).
Organic carbon: 2.4%, good.
Nutrient holding capacity (CEC): 16.7 cmol/kg, moderate.
Water the top 30 cm holds for plants: 0.073 cm³ per cm³, low.
Potato grows best at pH 5.5 to 6.6; the map pH here, 5.29, is below that range.
These are modelled values for a 1 km square, not a test of your field. A soil test gives exact values.
Source: Agro-ecological regions of Sri Lanka (WGS84) (copied 2026-12-05).
Source: Potato — Fertilizer Recommendation & Soil Requirements (copied 2026-08-27).
```

Notice the honesty line: the map is a model of a 1 km square, **not** a measurement of the farmer's field.

### 4.3 `soil.test`: reading the farmer's own soil test

**Inputs:** crop and the test result (pH, and texture if known).

**Real answer** ("My soil test says pH 5.2, loam, growing tomato"):

```
Your soil test shows pH 5.2. Tomato grows best at pH 5.5 to 7.5, so your soil is below that range (too acidic).
This uses the soil test result you gave.
Agricultural lime to raise the top 15 cm to about pH 6.5, from pH 5.2 (kg per hectare): loam 5100.
This lime table is an international FAO example, not tested on Sri Lankan soils. Split large amounts over more than one season.
Source: Tomato — Fertilizer Recommendation & Soil Requirements (copied 2026-08-27).
Source: FAO Fertilizer and Plant Nutrition Bulletin 16, Table 38 (copied 2026-08-27). Check with your Agriculture Instructor before applying.
```

**Lime rows are never blended.** If the pH is 5.3 (between the 5.2 and 5.4 rows), both rows are shown and the answer says no amount in between is worked out. If the pH is beyond the table, the nearest row is shown and the answer says so.

### 4.4 `soil.guidance`: any other soil question

**Inputs:** the question (and optionally the crop).

It searches the 682 passages with SQLite's full-text search (FTS5, ranked by BM25, a standard relevance score) and quotes the best two, each shortened to about 280 characters at a word boundary, each with its source.

**Real answer** ("How do I add organic matter to my soil?"): it quoted a compost-making passage and a manure passage. See section 10 for a data-quality problem this example exposed.

---

## 5. Why the answers can be trusted

The rule from the cloud system carries over: **the language model never generates a dose.** On the phone there is no model in the soil path at all.

Four protections, from [ADR 0007](../../decisions/0007-offline-soil-agent.md):

1. **Verbatim.** Amounts are copied by the build tool from DOA table cells. A hand-written selection file says *which* table means *what*, but contains no numbers. The build fails if a selected cell is not a number.
2. **Bound.** Every number in a sentence is attached to the payload field it came from (a "bound value", for example field `s0.urea.ha` = 500, unit tenths of kg/ha). The Judge re-reads that field from the payload and rejects the answer if they differ by even 0.1.
3. **Labelled.** Numbers that are worked out (field totals) are called "about" and "approximate", and the table value is always shown next to them.
4. **Caveated.** Each source gets a line with its copy date, and fertilizer and lime amounts add "Check with your Agriculture Instructor before applying."

**Example of a check that would catch a mistake:** if a bug made the renderer print "Urea 60" when the payload says 50, the Judge rule GRD-03 finds that the bound value (600 tenths) does not equal the payload field (500 tenths) and refuses the answer. The farmer would get "could not be verified" instead of a wrong dose.

---

## 6. Decisions I made while you were away

You asked me to decide and continue unless a decision was really important. These are the ones worth knowing:

| # | Situation | Decision | Why |
|---|---|---|---|
| 1 | Paddy has 11 tables; an answer may hold at most 12 sentences and 1,200 characters | When several tables fit, list their **names** (at most 6) and ask for what tells them apart; never print several schedules | Short, and the farmer cannot use the wrong table by mistake |
| 2 | The freshness rules never let "advice" cite a source with no expiry date | Schedules are worded as **facts** ("The DOA recommends…"), not advice ("You should apply…") | It is also the honest description: the agent reports what the page says |
| 3 | The soil map is a model, not a measurement | Map values are recorded as **model** evidence with uncertainty "modelled 1 km grid", and every map answer says so | Never present a model as a test of the field |
| 4 | The only numeric lime table is international (FAO), not DOA | Use it, but say it is an FAO example not tested on Sri Lankan soils, and to split large amounts | Better than no number; honest about the source |
| 5 | Location says dry zone but the farmer says wet zone | **What the farmer says wins** over the map | The farmer knows their field |
| 6 | Packs cannot be committed (redistribution rights unconfirmed) | The app **reads** packs from `<documents>/packs/soil` and `<documents>/packs/soil_map`; if they are missing the agent is simply not offered; if they fail their checks it is left out and the reason is logged | No crash, no damaged data, and delivery can be decided later |
| 7 | The app had its own `cropValueType` and so did contracts | Removed the app's copy; both now use the contracts one | Two definitions of one type would clash |
| 8 | Sinhala and Tamil catalogs must contain every sentence | They carry the English sentences, marked unreviewed | The local run is English only for now; the catalogs stay complete |

---

## 7. Problems found and fixed along the way

These were found by testing, not by luck:

1. **Repeated choice names.** On the real packs, "What fertilizer for rice in Anuradhapura, irrigated?" listed "Intermediate and Dry zones, irrigated" three times, because those three tables differ only by variety age, which their names do not mention. **Fix:** choice names now add the condition that tells them apart ("…, 3 month varieties", "…, 3.5 month varieties").
2. **Lime wording.** "Lime table, starting from pH 5.2" was unclear. I read the source and found the table means "kg/ha of agricultural lime to raise the top 15 cm to about pH 6.5". **Fix:** the sentence now says exactly that, plus the FAO caveat.
3. **Keywords firing inside other words.** The keyword plan matches keywords as *parts* of words. My first keyword list had "ph" (which is inside "**ph**oto" and "**ph**one") and "lime" (inside "c**lime**te"). A weather question about the climate would have woken the soil agent. **Fix:** a safe list (`soil`, `fertili`, `urea`, `tsp`, `manure`, `compost`, `dolomite`, `liming`, `acidic`) and a test that "climate", "photo", "phone" and "mop" do not trigger it.
4. **Worst-case answer too long.** A stress test (6 stages × 3 fertilizers + field totals) produced 1,264 characters, over the 1,200 limit. **Fix:** field totals are written once per line without repeating the fertilizer names ("(your field: about 20.2, 78.9, 10.1 kg)"). Real answers are well below the limit (the 1-acre okra answer is 674 characters).
5. **A wrong figure in the ADR.** It said the map would be about 1.2 MB compressed; the real figure is 2.3 MB. Corrected.

---

## 8. How it was checked

| What | Result |
|---|---|
| Pack builder tests (Python, `pytest` + `ruff`) | 98 passed, 1 skipped (map test needs `rasterio`; it passes in the engine's environment) |
| Contracts package (value types, ports) | 278 passed |
| Knowledge package (pack readers, checks against the manifest) | 130 passed |
| Agents package (rules, runner, renderer, registration, Judge) | 627 passed |
| App (pack opening; one test opens the real built packs) | 293 passed |
| `dart analyze` / `flutter analyze` | No issues (the app's 9 existing deprecation notices are untouched) |
| Real packs, 7 farmer questions, end to end through synthesizer and Judge | 7 of 7 PASS |

**What the soil tests cover:**
- **Rules:** texture triangle, pH bands, depth averages, schedule choice (zone, water, district with different capitals), lime rows (exact, between, beyond), field totals.
- **Runner:** every operation's success, partial and failure paths. That includes missing or wrong-typed input, unknown crop, an ambiguous crop name, a place in the sea, a missed deadline, cancellation while the map is read, an unreadable pack (retryable) and a damaged pack (not retryable).
- **Conformance kit** (the shared checklist every agent must pass), run on 8 answer shapes. It checks that every sentence exists in all three languages with the same placeholders, every number is found by the Judge, the payload survives storage unchanged, evidence freshness is honest, and a bad request fails without crashing.
- **Judge, end to end:** the real synthesizer and Judge accept every answer shape, and the longest possible schedule fits the size limits.

**Eval kit check (English dev split, reporting only, no tuning):** the soil keywords pick all **19 of 19** English soil questions. They also fire on **7 of 53** other agents' questions, for example "I dug up the soil and found a worm" (a pest question). That matters for section 9.

---

## 9. What works today, and what does not yet

The agent is complete, but **the step that feeds it was not changed**, by agreement. Today's keyword plan has three limits for soil questions:

1. **It runs every soil operation at once.** If a soil keyword appears, the keyword plan selects *all* soil operations whose inputs have a turn slot of the right type. "How much fertilizer for okra?" plans `soil.fertilizer`, `soil.profile` and `soil.guidance` together. With GPS on, the answer includes a soil profile nobody asked for. With GPS off, the validator asks for a location, because `soil.profile` needs one, even though the fertilizer table does not.
2. **The crop comes from the farm profile, not the question.** The turn inputs fill the crop only from the farmer's saved profile. "Fertilizer for okra" with no profile crop makes the validator ask "which crop?", even though the question says okra.
3. **Field size, conditions and soil test are never filled.** There are no turn slots for them yet, so `soil.test` is never planned, and fertilizer answers are partial when a choice depends on irrigation or variety.

The companion document, [planner-parser-proposal.md](planner-parser-proposal.md), designs the deterministic question parser that fixes all three without a language model.

---

## 10. Known issues and follow-ups

| Issue | Effect | Suggested action |
|---|---|---|
| **Analyst notes in the knowledge base.** Some crop pages contain notes written for the knowledge-base authors, for example "Explicitly stated: … This is stated directly in the Fertilizer section's lead sentence". The guidance answer quoted one. | A farmer may see a confusing sentence | Clean the source pages, or have the pack builder skip such sections |
| **Pack delivery** | Packs are read from app storage but nothing puts them there yet | Decide bundling or download after the redistribution rights are confirmed |
| **Redistribution rights** for DOA text and the soil database | Packs are not committed or shipped | Confirm with the data owners |
| **Weak search for definitions** ("what is CEC") | Guidance may quote a less relevant passage | Add a small glossary pack or headings boost; measure on the eval kit |
| **Plantation crops** (tea, rubber, coconut) | Answered from passages, not tables | Model their tables in the selection file |
| **Sinhala and Tamil** | English text in those catalogs | Translate and review when the local run adds them |
| **A dedicated dosage Judge rule** | Today the general rules (GRD-03, FRS-03) do the work | Add a rule such as "a fertilizer amount never appears without its caveat" |

---

## 11. Where the code is

| Area | Files |
|---|---|
| Pack builders and schemas | `knowledge_packs/tools/build_soil_knowledge_pack.py`, `build_soil_map_pack.py`, `knowledge_packs/schema/soil_*_v1.sql`, `knowledge_packs/sources/soil/` |
| Types and ports | `packages/croptimum_contracts/lib/src/tasks/soil.dart`, `.../ports/soil_knowledge.dart` |
| Pack readers | `packages/croptimum_knowledge/lib/src/soil/` (`verified_pack.dart`, `sqlite_soil_knowledge.dart`, `sqlite_soil_map.dart`) |
| The agent | `packages/croptimum_agents/lib/src/soil/`: `soil_rules.dart` (pure rules), `soil_task_runner.dart` (the four operations), `soil_finding.dart` (payload and codecs), `soil_renderer.dart` + `soil_messages.dart` (wording), `soil_payload_view.dart` (what the Judge reads), `soil_registration.dart` |
| App wiring | `apps/mobile/lib/app/soil_packs.dart`, `assistant_composition.dart` |
| Decisions | `docs/decisions/0007-offline-soil-agent.md`, `docs/plans/soil-agent/plan.md` |

**Commits** (oldest first): ADR and plan · pack builders · contracts ports · pack readers · the agent · app wiring · choice-label and lime fix · docs · keyword fix · these two reports.

### The core 20% worth reading first

1. `selectSchedules` in `soil_rules.dart`: the "unknown rules nothing out" filter and how it names what differs. This is the heart of choosing a fertilizer table.
2. `_EvidenceBuilder` in `soil_task_runner.dart`: every source becomes evidence with honest freshness, built twice (draft, then assessed by the freshness policy).
3. `SoilFields` and `SoilPayloadView.field` in `soil_payload_view.dart`: the unit is part of the field name (`s0.urea.ha` versus `s0.urea.plant`), because the Judge asks for a field's unit without seeing the payload.
4. `sourceCaveats` in `soil_renderer.dart`: why every cited document gets exactly one caveat (Judge rule FRS-03).

---

## 12. Questions to think about

1. `selectSchedules` treats an unknown fact as "rules nothing out". Suppose the parser later extracts "irrigated" wrongly from "I have no irrigation". What happens to the answer, and which layer should catch that mistake: the parser, the agent, or the Judge?
2. The soil map pack is 2.3 MB to download, and the knowledge pack 0.4 MB. They change at very different rates. How would you design the update check so a phone on mobile data downloads only what changed, and what must the app do if a download stops halfway through a pack it is currently reading?
