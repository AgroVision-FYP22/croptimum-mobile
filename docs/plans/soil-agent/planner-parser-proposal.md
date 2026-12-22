# Proposal: a deterministic question parser for planning

**Status:** Stage A (the readers, section 5) is built, with the differences listed in [ADR 0010](../../decisions/0010-message-reader.md). Stage B (operation triggers, section 6) is **not built**. The rest of this document is the proposal as written.
**Original status:** design proposal, not built. The soil agent branch was scoped to "agent + packs only", so nothing here is implemented. Building it needs your go-ahead and an ADR, because it changes the turn inputs and the agent registration contract.
**Date:** 22 December 2026. **Scope:** English questions only (the local run is English only for now).

---

## 1. The problem in one paragraph

The soil agent can now answer fertilizer, soil-profile, soil-test and general soil questions. But the step **before** it, the one that reads the farmer's question and decides which tasks to run, was built for weather and pest photos. For soil questions it makes three mistakes:
- It runs every soil operation at once.
- It ignores the crop written in the question.
- It never fills the field size, the farming conditions or the soil test.

This document shows exactly what happens today, then proposes a small set of **fixed rules (no language model)** that fix all three. It also covers how far fixed rules can go with the real difficulty you raised: words can mean different things.

---

## 2. What happens today, step by step

A turn passes through three steps before any agent runs:

```
question ──▶ (1) Turn inputs ──▶ (2) Planner ──▶ (3) Validator ──▶ executor ...
             fills "slots"       chooses tasks   checks the plan
```

### Step 1: Turn inputs fill the slots

A **slot** is a named, typed value the turn carries. There are five today (`apps/mobile/lib/app/turn_inputs/turn_inputs.dart`):

| Slot | Type | Filled from |
|---|---|---|
| `question` | Question | The text the farmer typed |
| `location` | Location | A **district named in the question** (`sri_lanka_places.dart`), else the saved field, else the phone's GPS |
| `date` | Date | Words like "tomorrow" (`turn_date_reader.dart`), or a date the farmer picked |
| `crop` | Crop | **Only** the crop saved in the farm profile |
| `photo` | Photo | An attached photo |

Note: the date and location readers are **already small deterministic parsers**. "Will it rain in Anuradhapura tomorrow?" gives `location` = Anuradhapura's district capital and `date` = tomorrow, with no model. This proposal adds more readers of the same kind.

### Step 2: The Planner chooses tasks

There are two planners:
- **The language-model planner** (`LocalSlmPlanner`): sends the question, the list of slots (name, type, filled or not) and the list of operations to a small model. The model returns a JSON plan. **It can only bind slots; it cannot put a value into one.** Its prompt says: "Preserve the user's stated crop, topic, date, and location by binding the matching available slots." If the crop slot is empty, the model can only ask for it.
- **The keyword plan** (`fallback_plan.dart`): used when there is no model (the case on the phone today). If any keyword of an agent appears in the question, it selects **every operation of that agent** and binds each input to the slot of the same type.

### Step 3: The Validator checks the plan

`PlanValidator` rejects unknown operations and wrong types, and turns a required input whose slot is empty into a **clarifying question** to the farmer.

### Three real examples of what happens today

**Example A:** "How much fertilizer should I put for 2 acres of okra?" (GPS on, no crop in the profile)

```
Slots:   question ✓   location ✓ (GPS)   date ✓   crop ✗   photo ✗
Keyword plan (soil keyword "fertili" matched → all soil operations it can bind):
{"action":"dispatch","tasks":[
  {"id":"t1","op":"soil.fertilizer","inputs":{"crop":{"from":"turn","id":"crop"},"location":{"from":"turn","id":"location"}}},
  {"id":"t2","op":"soil.profile","inputs":{"location":{"from":"turn","id":"location"}}},
  {"id":"t3","op":"soil.guidance","inputs":{"question":{"from":"turn","id":"question"}}}]}
Validator: crop is required by t1 and the slot is empty → ask "Which crop?"
```

The farmer said okra, but is asked "Which crop?". "2 acres" is lost. A soil profile nobody asked for is also planned. (`soil.test` is left out only because no slot has its type.)

**Example B:** "My soil test shows pH 5.2. I grow tomatoes. How much lime?"

Today: soil keywords match, but `soil.test` needs a SoilTest input that no slot provides, so it is left out. The farmer gets a soil profile and general guidance instead of an answer about *their* test.

**Example C:** "I dug up the soil and found a black-grey worm" (a pest question)

Today: "soil" matches, so all soil operations run next to the pest agent. The eval kit's English dev split shows this happens for **7 of 53** non-soil questions. On the positive side, the same keywords find **19 of 19** real soil questions.

---

## 3. The proposal in one picture

```
question
   │
   ▼
(1) Turn inputs ─────────────────────────────────────────────────────────
   │   existing:  date reader, location reader
   │   NEW:       crop reader, area reader, conditions reader, soil-test reader
   │              → values go into NEW typed slots: crop (from text), area,
   │                fertilizer_conditions, soil_test
   ▼
(2) Planner ─────────────────────────────────────────────────────────────
   │   language model (when present): unchanged, sees more slots filled
   │   NEW keyword plan: each OPERATION declares its own trigger rules,
   │                     instead of "any agent keyword → all its operations"
   ▼
(3) Validator ── unchanged
```

There are two changes, both deterministic:
- **Readers** (stage A) put facts from the question into typed slots.
- **Operation triggers** (stage B) choose *which* soil operation, not "all of them".

---

## 4. Why the values go into slots and not into the Planner

You asked earlier: "Why can't the planner fill in the values and just give the task?" In this codebase the answer is that the **plan only refers to slots**. The plan format has no place to write a value such as "okra" or "2 acres"; a binding says "take the value from slot `crop`". That design is deliberate, for four reasons:

1. **Every value is validated once, by type.** A slot holds a `FieldArea`, not the text "2 acres". The agent never parses text.
2. **Every value is versioned and recorded.** Slots get a digest in the Blackboard, so an answer can be traced to exactly what was read.
3. **Both planners benefit.** The language-model planner sees `area: present=true` and simply binds it. Its prompt grows by three short slot lines, not by examples.
4. **It is the existing pattern.** Dates and places already work this way.

So the "parser" is a set of **turn-input readers**, and the Planner stays a chooser of tasks.

---

## 5. Stage A: the readers

Each reader follows four rules, learned from the date reader:
- **It extracts facts, not meanings.** A number with a unit, or a name from a closed list. It never decides what the farmer "wants".
- **The value must be visibly in the text.** Every value comes with the span of words it was read from. If you cannot point at the words, there is no value.
- **When in doubt, leave it empty.** Two different crops, two areas, or a negation the reader cannot resolve all give *no value*, plus a note. The soil agent already treats an unknown fact as "rules nothing out" and asks for it.
- **It records a note when a value is approximate**, like the existing `approximate_location` note, and the answer then says so.

### 5.1 Crop reader → slot `crop`

- **Source of names:** a closed list (lexicon) of crop names and aliases. The soil pack already has 24 crops and 99 aliases ("rice", "paddy", "tomatoes", "brinjal", "long beans"…); disease and pest packs add theirs. The reader looks for the longest match of 1–3 words.
- **Precedence:** a crop named in the question wins over the saved profile crop, because the farmer may ask about a different plot.
- **Refuses:** two different crops ("okra and chilli") → no value + note `several_crops`; the planner can ask, or a later version can plan one task per crop.

| Question | Read | Why |
|---|---|---|
| "fertilizer for 2 acres of okra" | `crop = okra` | listed name |
| "urea for my paddy field" | `crop = paddy` | alias of paddy |
| "my brinjals are yellow" | `crop = brinjal` | plural handled |
| "okra or beans, which is better" | none + note | two crops |
| "how much urea per acre" | profile crop, else none | nothing in text |

### 5.2 Area reader → slot `area` (FieldArea)

- **Grammar:** a number, then a unit. Numbers: `2`, `2.5`, `1/2`, `half`, `one`…`ten`, `a`/`an`. Units: acre(s)/ac, hectare(s)/ha, perch(es)/perches, square metre(s)/m2/sqm.
- **Refuses:** a number not followed by an area unit ("2 weeks", "50 kg"), or two different areas.

| Question | Read |
|---|---|
| "for 2 acres of okra" | `FieldArea(20 tenths, acre)` |
| "half an acre" | `FieldArea(5, acre)` |
| "my 40 perch land" | `FieldArea(400, perch)` |
| "1 ha of maize" | `FieldArea(10, hectare)` |
| "apply 50 kg urea" | none (kg is not an area) |
| "top dressing after 2 weeks" | none |

### 5.3 Conditions reader → slot `fertilizer_conditions`

These are the facts that pick between DOA tables:

| Fact | Phrases (examples) | Negations handled |
|---|---|---|
| Zone | "dry zone", "wet zone", "intermediate zone", "up country"/"low country" (elevation only, no zone) | — |
| Water | "irrigated", "under irrigation", "tank water", "rainfed", "rain-fed", "depends on rain" | "no irrigation", "not irrigated", "without water supply" → rainfed |
| Cropping | "upland", "highland", "paddy land", "rice field (for another crop)" | — |
| Growth habit | "pole beans", "climbing", "bush beans" | — |
| Variety age | "3 month variety", "3½ months", "105 day variety" (÷ 30, then the nearest table age: 3, 3.5 or 4) | — |
| District | a district name; it also fills `location` through the existing place reader | — |

**Negation is handled only in a small fixed window.** The reader checks the 3 words before a water term for `no`, `not`, `without` or `don't`. Anything more complex gives no value. For example, "I used to irrigate but this season I can't" gives no value, and the agent then lists the tables and asks.

### 5.4 Soil-test reader → slot `soil_test` (SoilTestValues)

- **Grammar:** `ph` followed within 3 words by a number between 3.0 and 10.0 ("pH 5.2", "ph is 5.2", "ph value of 5.2", "pH: 5.2"). Optional texture words: sandy loam, loam, clay loam (and "clayey", "sandy" mapped only when unambiguous).
- **Refuses:** a pH outside 3–10, two different pH values, or "pH" with no number ("is my pH ok?" → no value, so the planner can ask for the test result).

| Question | Read |
|---|---|
| "soil test shows pH 5.2" | `SoilTestValues(52)` |
| "ph is 5.8, loam soil" | `SoilTestValues(58, loam)` |
| "is a pH of 12 bad" | none (out of range) |
| "what pH does okra need" | none (no number) |

---

## 6. Stage B: operation triggers

Today the keyword plan works per agent: any keyword selects all its operations. The proposal moves keywords to **each operation**, declared in that agent's registration (so the registry stays the one place agents are described). Each trigger has a precedence; within one agent **only the highest-precedence operation that fires is planned**, unless two different topics are clearly asked.

Proposed soil triggers, highest first:

| Precedence | Operation | Fires when |
|---|---|---|
| 1 | `soil.test` | slot `soil_test` is filled |
| 2 | `soil.fertilizer` | a fertilizer word (fertili*, urea, tsp, mop, "top dressing", "basal") **and** a crop (slot or text) |
| 3 | `soil.profile` | a soil-description phrase ("my soil", "soil type", "what soil", "soil in <place>", "soil like") and no fertilizer word |
| 4 | `soil.guidance` | any other soil keyword, **and** no other agent's operation fired with a stronger match |

The last rule fixes Example C. "I dug up the soil and found a worm" fires the pest agent strongly ("worm"), and "soil" alone is only a weak match, so soil guidance is not added.

### The three examples again, with the proposal

**Example A:** "How much fertilizer should I put for 2 acres of okra?"

```
Readers: crop = okra (from text)   area = 2 acres   location = GPS
Trigger: soil.fertilizer (fertilizer word + crop)
Plan:   {"action":"dispatch","tasks":[{"id":"t1","op":"soil.fertilizer",
          "inputs":{"crop":{"from":"turn","id":"crop"},
                    "location":{"from":"turn","id":"location"},
                    "area":{"from":"turn","id":"area"},
                    "conditions":{"from":"absent"}}}]}
Answer: the okra table with "your field: about … kg" (as in the report, section 4.1)
```

**Example B:** "My soil test shows pH 5.2. I grow tomatoes. How much lime?"

```
Readers: soil_test = pH 5.2   crop = tomato
Trigger: soil.test (precedence 1)
Answer: "Your soil test shows pH 5.2. Tomato grows best at pH 5.5 to 7.5 … lime …"
```

**Example D:** "Paddy fertilizer for my field in Anuradhapura, it is irrigated, 3½ month variety"

```
Readers: crop = paddy   location = Anuradhapura (existing reader)
         conditions = {water: irrigated, varietyAge: 3.5}
Trigger: soil.fertilizer
Agent:   map cell → dry zone; water and age from conditions → exactly one table
Answer:  the full dry-zone irrigated 3.5-month schedule
```

---

## 7. The meaning problem: what fixed rules can and cannot do

You were right that word search cannot understand meaning. The design does not try to. It splits the job:

| Job | Who does it | Why that is safe |
|---|---|---|
| Find **facts** in the text (crop name, number + unit, pH value, district) | Readers | Facts have a fixed shape; they can be checked against closed lists and ranges |
| Decide **which task** | Triggers with precedence | A wrong choice gives a wrong *kind* of answer, never a wrong number; the Judge still checks every number |
| Decide **what the farmer means** in a hard sentence | Nobody guesses | Unclear means empty slots, and the agent or validator **asks** |

Tricky phrasings and what the design does:

| Question | Reader result | Outcome | Good? |
|---|---|---|---|
| "I don't irrigate my paddy" | water = rainfed (negation in window) | rainfed table | ✓ |
| "Last year I irrigated, this year no water" | conflict → no value | lists irrigated and rainfed tables, asks | ✓ safe |
| "Is 50 kg urea enough for 1 acre of okra?" | crop okra, area 1 acre ("50 kg" is not an area) | okra table with field totals; the farmer compares | ✓ (it does not judge "enough") |
| "My neighbour's soil is acidic, mine is fine" | no pH value | guidance, not test | ~ acceptable |
| "Can I use lime instead of urea?" | — | fertilizer trigger needs a crop; no crop → guidance | ~ partial |
| "pH 5.2 or 5.8, I'm not sure" | two values → none | asks for the test result | ✓ safe |

The principle: **a reader error can only remove information, never invent it.** Every value is a span of the farmer's own words, and when the readers fail, the system asks.

### When a language model is available later

The readers stay. They run **before** the model, so the model sees `crop: present=true` and only has to choose tasks. That shortens its job and its output. The readers can also check the model: if the model's plan implies a fact (for example it plans `soil.test`) but the `soil_test` slot is empty, the plan is rejected as ungrounded. This is the "planner proposes, runtime disposes" rule of AGENTS.md applied to inputs.

---

## 8. Exact changes, by package

| Package / file | Change | Size (estimate) |
|---|---|---|
| `apps/mobile/lib/app/turn_inputs/turn_inputs.dart` | Add 3 slots: `area` (Area), `fertilizer_conditions` (FertilizerConditions), `soil_test` (SoilTest); crop slot may now come from the question | ~20 lines |
| `apps/mobile/lib/app/turn_inputs/` new `crop_reader.dart`, `area_reader.dart`, `conditions_reader.dart`, `soil_test_reader.dart` | The readers of section 5, each a pure function `read(text) → value + span + notes` | ~400 lines + tests |
| `apps/mobile/lib/app/turn_inputs/turn_input_builder.dart` | Call the readers; crop from text overrides profile crop | ~30 lines |
| `packages/croptimum_agents/lib/src/registration/agent_registration.dart` | **Contract change:** optional `triggers` per operation (keywords, required slots, precedence) | ~60 lines |
| `packages/croptimum_agents/lib/src/registration/registration_helpers.dart` | `keywordFallback` uses operation triggers when present, the agent keywords otherwise, so weather and pest are unchanged | ~60 lines |
| `packages/croptimum_agents/lib/src/soil/soil_registration.dart` | Declare the four soil triggers | ~40 lines |
| `apps/mobile/lib/app/fallback_plan.dart` | Uses the new selection; binding logic unchanged | ~10 lines |
| Crop lexicon | Built from the soil pack's crop names and aliases (plus disease and pest packs), read once at start-up through the existing `SoilKnowledge` port, with a new `cropNames()` method | ~40 lines |
| `docs/decisions/0008-…` | ADR: readers fill typed slots; operation triggers | 1 page |
| Planner prompt | **No change in wording**; the slot list shows 3 more entries | 0 lines |

Nothing changes in the orchestration package, the validator, the executor, the Judge or the soil agent itself. The soil agent already accepts `area`, `conditions` and `test`.

---

## 9. How we would know it works

Measured on the eval kit's English questions. **Dev split for building, test split only for the final report, never tuned on.**

| Measure | Today | Target |
|---|---|---|
| Soil questions routed to the right soil operation | not measured (all ops run) | report the number; aim high, explain every miss |
| Non-soil questions that wrongly run a soil task | 7 / 53 | 0–1 |
| Crop read correctly from text | 0 (text ignored) | ≥ 95 % on questions that name one crop |
| Values read that are **not** in the text | — | **0**: a hard gate; any case fails the build |
| Answers that ask instead of guessing on unclear questions | — | report |

Every reader gets table tests like the examples above, including the refusals. A property test checks the span rule: the extracted span must be a substring of the question.

---

## 10. Milestones

| # | What | Done when |
|---|---|---|
| P0 | ADR 0008 and your review of this proposal | Accepted |
| P1 | Crop and area readers + slots | Table tests pass; Example A answers fully |
| P2 | Soil-test and conditions readers | Examples B and D answer fully |
| P3 | Operation triggers in the registration; keyword plan uses them | Example C no longer adds soil; weather and pest tests unchanged |
| P4 | Eval run on the English dev split; fix and report | Numbers in section 9 reported |
| P5 | (When a model lands) grounding check of model plans against slots | Ungrounded plans rejected in tests |

---

## 11. Decisions I need from you

1. **Crop from text over profile crop.** I propose the question wins. The alternative, profile wins, is safer if farmers often write about a crop they don't grow.
2. **One soil operation per turn by default.** I propose yes (precedence). The alternative is allowing fertilizer and profile together when both are clearly asked.
3. **Where the triggers live.** I propose in `AgentRegistration` (agent-owned, keeps the registry the single source of truth). The alternative is a separate table in the app (no contract change, but two places to update).

---

## 12. Questions to think about

1. The readers fill slots *before* planning, so a reader mistake reaches every planner. The Judge checks numbers against the payload, not against the question. Which check would catch a reader that read "5.2" from "5.2 kg of urea" as a pH, and where should it sit?
2. The span rule says every value must be visible in the text. Variety age "105 days" becomes 3.5 months, a value that is *not* literally in the text. Is that a violation, and how would you record the conversion so it can be audited?
