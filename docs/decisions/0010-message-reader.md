# ADR 0010: fixed rules read the farmer's facts into turn slots

Status: accepted, English only. Date: 22 December 2026, extended 23 December 2026.

## Context

The turn had five slots: question, location, date, crop and photo. The crop came only from a saved profile, which the app does not supply yet, so "how much urea for 2 acres of maize?" made the app ask for the crop. The soil operations already accept a field size, table conditions and a soil test, but nothing filled them.

## Decision

Readers in `apps/mobile/lib/app/turn_inputs/` fill typed slots before planning. They are Stage A of the [proposal](../plans/soil-agent/planner-parser-proposal.md). No model is involved.

| Slot | Reader | Reads |
|---|---|---|
| `location` | `TurnLocationResolver` | One district, or one of 333 towns |
| `crop` | `CropReader` | One crop, by the names in the soil pack and a list of other crops |
| `area` | `readArea` | A number and an area unit |
| `fertilizer_conditions` | `readConditions` | Zone, water, cropping, growth habit, variety age, district |
| `soil_test` | `readSoilTest` | pH 3.0 to 10.0, and the texture if the lime table has it |

1. **A reader can lose a fact but must not make one up.** Every value comes with the words it was read from. Two crops, two sizes, a range, a pH out of range or an unresolved negation give no value and a note.
2. **Nothing is rounded.** The value types hold tenths. A quarter acre is stored as 40 perches, which is exact; a third of an acre and pH 5.25 are refused. The one approximation is a variety age in days, stored as the 3, 3½ or 4 month table class within a week of it, with a note.
3. **The message wins over the saved crop.** An unclear crop is asked for; the saved one does not replace it.
4. **Crop names come from the pack**, through a new `SoilKnowledge.cropNames()`. Three names are not looked for because they are other words in a message: "til", "ala" and "vee". If the names cannot be read, no crop is filled and the rest of the turn goes on.
5. **Notes stay in `TurnInputs.readings`.** Turn notes are stated in every answer, and "two crops were named" does not belong in a forecast.
6. **The keyword plan skips `soil.test` when no test was read.** The new slot would otherwise make it ask every soil question for a test.

### Dates

An English time gone by ("three weeks ago", "yesterday", "last month", "last Monday", a past date) is background when the message also names a day to come. So is "now" beside another day. The farmer is still asked when the message asks about both ("did it rain yesterday, and will it rain tomorrow?") or joins them ("now or tomorrow"). "Last Monday" used to be read as next Monday. Sinhala and Tamil behave as before.

### Towns, other crops and rain (23 December)

The development questions of the Planner evaluation showed that a town, or a crop outside the soil pack, was asked for although the farmer had given it. The lists below were written for the whole country, not from the missed questions, and the sealed test questions were not read.

- **Towns** (`sri_lanka_towns.dart`): 333 towns of the 25 districts, with positions from GeoNames (CC BY 4.0, looked up once through the Open-Meteo geocoding service). A town gives its own position and its district for the fertilizer tables. "Ella, Badulla" is Ella. Two towns are asked about. A town whose position could not be confirmed is not in the list, so its farmer is still asked for a place.
- **Other crops** (`other_crops.dart`): about 100 crops the pack does not name. The soil agent then says that its guides do not list the crop. A name with another common meaning, such as lime or rubber, counts only as "lime tree" or "rubber plantation". "Turmeric beside my paddy" now names two crops and is asked about.
- **Districts:** a district after "be", "if" or "when" ("what will it be like in Galle") was dropped from the conditions. That was a mistake.
- **Rain:** "I grow maize with the rain" and "we rely on rain water" mean rainfed.
- **Prices:** "today's coconut price" beside "rain tomorrow" is not a second forecast day.
- **Asking:** a missing crop or soil test is asked for by name, and a declined question lists what the app can answer. The Sinhala and Tamil wording is a machine draft for a native speaker to review.

## Differences from the proposal

- "No water" and "can't irrigate" give no value. They can describe today, not how the crop is grown.
- "I irrigated yesterday" is an event and gives no value.
- A pH the farmer wants ("raise the pH to 6.5") is not a soil test.
- Up to five words may stand between "pH" and its number, but only linking words such as "of" and "my soil is".

## Evidence

The 84 English originals of the evaluation kit, with the topic taken from the dataset, the real soil packs and no saved profile. All 84 are in the kit's development half, and they were looked at while building, so this is not a held-out result.

| | Before | After |
|---|---|---|
| Soil questions that get an answer instead of a request for input | 1 of 16 | 11 of 16 |
| of which one fertilizer table with amounts | 0 | 3 |
| of which a list of tables and what to say to pick one | 0 | 7 |
| of which general guidance | 1 | 1 |
| Values read that are not in the message | n/a | 0 of 88 |

Four of the five still asking are about turmeric (2), capsicum and cinnamon, which the pack does not name. The fifth is a follow-up that names no crop.

These counts are from 22 December, before the lists above. On the 79 scored development questions of the Planner evaluation, the whole plan is now right for 75, from 68. Those questions pointed to the gaps, so this too is a development result.

## Consequences

- The default topic Planner has no entry for `soil.test`. The keyword plan and both trained-adapter modes ([ADR 0009](0009-topic-planner.md), [ADR 0012](0012-whole-plan-planner.md)) use the soil test.
- The whole-plan Planner is shown the words each value was read from.
- The keyword plan still selects every soil operation it can bind. With the crop now known, a disease question that mentions soil can get a fertilizer answer. Operation triggers (Stage B) are the fix.
- A district in the message also narrows the fertilizer table.
- The phrase lists are English and finite. Unlisted wording is missed, and the agent asks.

Not built: operation triggers, answers to a pending question such as "rainfed", two locations in one message, and Sinhala or Tamil.
