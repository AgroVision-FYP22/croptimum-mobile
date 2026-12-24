# ADR 0010: fixed rules read the farmer's facts into turn slots

Status: accepted, English only. Date: 22 December 2026, extended 23 and 24 December 2026.

## Context

The turn had five slots: question, location, date, crop and photo. The crop came only from a saved profile, which the app does not supply yet, so "how much urea for 2 acres of maize?" made the app ask for the crop. The soil operations already accept a field size, table conditions and a soil test, but nothing filled them.

## Decision

Readers in `apps/mobile/lib/app/turn_inputs/` fill typed slots before planning. No model is involved.

| Slot | Reader | Reads |
|---|---|---|
| `location` | `TurnLocationResolver` | One district, or one of 333 towns |
| `crop` | `CropReader` | One crop, by the names in the soil pack and a list of other crops |
| `area` | `readArea` | A number and an area unit |
| `fertilizer_conditions` | `readConditions` | Zone, water, cropping, growth habit, variety age, district |
| `soil_test` | `readSoilTest` | pH 3.0 to 10.0, and the texture if the lime table has it |
| `pest_name` | `readPestName` | One pest, by a fixed list of names |
| `date` | `TurnDateReader` | One day, see below |

1. **A reader can lose a fact but must not make one up.** Every value comes with the words it was read from. Two crops, two sizes, a range, a pH out of range or an unresolved negation give no value and a note.
2. **Nothing is rounded.** The value types hold tenths. A quarter acre is stored as 40 perches, which is exact; a third of an acre and pH 5.25 are refused. The one approximation is a variety age in days, stored as the 3, 3½ or 4 month table class within a week of it, with a note.
3. **The message wins over the saved crop.** An unclear crop is asked for; the saved one does not replace it.
4. **Crop names come from the pack**, through a new `SoilKnowledge.cropNames()`. Three names are not looked for because they are other words in a message: "til", "ala" and "vee". If the names cannot be read, no crop is filled and the rest of the turn goes on.
5. **Notes stay in `TurnInputs.readings`.** Turn notes are stated in every answer, and "two crops were named" does not belong in a forecast.
6. **The keyword plan skips `soil.test` when no test was read.** The new slot would otherwise make it ask every soil question for a test.

### Dates

An English time gone by ("three weeks ago", "yesterday", "last month", "last Monday", a past date) is background when the message also names a day to come. So is "now" beside another day. The farmer is still asked when the message asks about both ("did it rain yesterday, and will it rain tomorrow?") or joins them ("now or tomorrow"). "Last Monday" used to be read as next Monday. Sinhala and Tamil behave as before.

### Towns, other crops and rain (23 December)

The development questions of the Planner evaluation showed that a town, or a crop outside the soil pack, was asked for although the farmer had given it. The lists below were written for the whole country, not from the missed questions, and the test questions were not read.

- **Towns** (`sri_lanka_towns.dart`): 333 towns of the 25 districts, with positions from GeoNames (CC BY 4.0, looked up once through the Open-Meteo geocoding service). A town gives its own position and its district for the fertilizer tables. "Ella, Badulla" is Ella. Two towns are asked about. A town whose position could not be confirmed is not in the list, so its farmer is still asked for a place.
- **Other crops** (`other_crops.dart`): about 100 crops the pack does not name. The soil agent then says that its guides do not list the crop. A name with another common meaning, such as lime or rubber, counts only as "lime tree" or "rubber plantation". "Turmeric beside my paddy" now names two crops and is asked about.
- **Districts:** a district after "be", "if" or "when" ("what will it be like in Galle") was dropped from the conditions. That was a mistake.
- **Rain:** "I grow maize with the rain" and "we rely on rain water" mean rainfed.
- **Prices:** "today's coconut price" beside "rain tomorrow" is not a second forecast day.
- **Asking:** a missing crop or soil test is asked for by name, and a declined question lists what the app can answer. The Sinhala and Tamil wording is a machine draft for a native speaker to review.

### Days and ranges (24 December)

An operation takes one day. The rule for a range is: **never answer one day as if it were the whole range.**

| The message says | What happens |
|---|---|
| "Saturday", "on Sat", "in 3 days", "4 days from now", "Monday next week", "20-12-2026", "tommorow" | That day is read. Several of these were answered as today before |
| "this weekend", "this week", "the next 3 days", "3-day forecast" | The first day still to come, and the answer says that only one day is covered (`one_day_covered`) |
| "next week", "this month", "this season", "in two weeks", "in 2 or 3 days", "before Friday", "from Monday", "20-25 Dec" | The farmer is asked which day |
| "next Friday", said on a Monday | Asked, because it can be this week's or next week's. Said on a Friday it is read |
| "two days after Friday", "poya day" | Asked: the day is not worked out |

- A range that is asked about is passed over when the message also names a day and the range only sets the scene: "I harvest next month. Will it rain tomorrow?".
- A day joined to a range that holds it ("tomorrow and the rest of the week") is read with the note. A day outside it is a second question, so the farmer is asked.
- "We sprayed on Monday" and "dry since Monday" are past. They used to be read as the coming Monday.

`DateRead.words` keeps the farmer's words, and the whole-plan Planner is shown them: `date:Date "on Friday"`. A day without words (today by default, "now", a picked day, Sinhala or Tamil) is shown as before, `date:Date`.

### Pest names (24 December)

`pest_names.dart` has two lists. The first maps names to the pest pack's own, and only where they mean the same pest or group: "BPH" is the brown plant hopper. The second holds pests the pack does not have, such as whitefly, mealybug and fall armyworm. The lookup then says that it has no written guidance; it is not given a similar pest. "Armyworm" alone is in the second list, because the pack's army worm is a rice species and a maize farmer probably means the fall armyworm.

"Worm", "bug", "hopper", "scale", "rat" and "green bug" are not read. Two pests, or one ruled out ("it isn't thrips"), give no value. Without the language model, a named pest is looked up and no photo is asked for.

### Two places or two crops (24 December)

The farmer is asked. Filling both was considered: the adapter was trained on `location1` and `location2`. But a forecast answer does not name its place, so two of them could not be told apart. Two cases that used to pick one silently now ask: "Ella or Badulla" (a town and its own district) and "maize and my paddy field".

`other_crops.dart` also has more spellings of the pack's crops, such as "brinjol", "egg plant" and "lady finger". A crop inside a pest name ("chilli thrips on my onions") counts only when no other crop is named.

### Effect on the Planner (24 December)

Measured on a Mac with the shipped model and adapter, on 48 questions written for this check, with the expected operations fixed before the run. They are a small development check, not an evaluation.

| Input line | Right operations |
|---|---|
| Before | 41 of 48 (choosing `pest.identify` for a named pest counts as right) |
| With the day's words | 40 of 48 |
| With the day's words and the pest name | 41 of 48 (only `pest.lookup` counts as right for a named pest) |

All ten questions about a named pest now reach `pest.lookup`; before, nine went to `pest.identify`, which needs a photo, and one was declined. The day's words brought no gain: "How much MOP for 2 acres of paddy today?" now also gets a forecast. The Planner adds a needless forecast to several questions that name a day, with or without the words.

## Deliberate limits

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
- The keyword plan still selects every soil operation it can bind. With the crop now known, a disease question that mentions soil can get a fertilizer answer. Rules that pick one operation from cue words (operation triggers) are the fix.
- A district in the message also narrows the fertilizer table.
- The phrase lists are English and finite. Unlisted wording is missed, and the agent asks.

Not built: operation triggers, answers to a pending question such as "rainfed", an answer for two places or a range of days, and Sinhala or Tamil.
