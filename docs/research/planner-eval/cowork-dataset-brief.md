# Brief: build an agricultural advisory question set

**Audience:** the person or tool creating the dataset. This brief is self-contained and safe to hand over. Do not add anything about how the system under test works. If you were told, or can guess, which software will be evaluated, ignore that and write as a farmer or adviser would.

## Example

```json
{"id":"c0001","group":"c0001","split":"dev","lang":"en","query":"will it rain on friday, want to dry my paddy","history":[],"context":["location_known","crop_known:rice","no_photo"],"gold":{"needs":[{"need":"weather_outlook","args":{"date":"friday"}}],"depends_on":[],"clarify":null,"unsupported":false},"tags":["single","noisy"],"provenance":"synthetic","review":{"a":null,"b":null,"final":null}}
```

## Goal

Produce a labelled set of farmer questions for judging how well a language model can break a question into the pieces of information needed to answer it. You are describing what a good adviser would need to look up or ask. You are not describing any software.

## What one case contains

One JSON object per line (JSONL), UTF-8, with these fields:

| Field | Meaning |
|---|---|
| `id` | Unique, stable, e.g. `c0001`. |
| `group` | Shared by paraphrases, near-duplicates and turns of one conversation. Use the `id` when a case stands alone. |
| `split` | `dev` or `test`. |
| `lang` | `en`, `si`, `ta`, or `mixed` (code-switched). |
| `query` | The farmer's message, exactly as typed. Keep typos, slang and missing punctuation where realistic. |
| `history` | Up to 3 earlier turns as `[{"role":"farmer"\|"adviser","text":"..."}]`, or `[]`. |
| `context` | Facts the adviser already has before reading the question. Allowed values listed below. |
| `gold.needs` | The information needs a complete answer requires (vocabulary below), each with `args`. |
| `gold.depends_on` | Pairs `[need, prerequisite]` where one need cannot be answered until the other is known. `[]` if none. |
| `gold.clarify` | `null`, or the single missing fact the adviser must ask for before anything else, using the context vocabulary. |
| `gold.unsupported` | `true` if the question is outside agricultural advice or cannot be answered from the listed needs. |
| `tags` | Strata tags (below). |
| `provenance` | `synthetic`, or `consented` with a consent reference. Never real personal data without consent. |

### Context vocabulary (use only these)

`crop_known:<crop>`, `crop_unknown`, `location_known`, `location_unknown`, `has_photo`, `no_photo`, `field_known`, `field_unknown`.

If a fact is not listed, it is not available. State the facts a question turns on: an outlook needs a place, identifying something from a picture needs a photo, and soil advice needs a crop. When such a fact is unknown and the question does not supply it, set `clarify` to it (`location_unknown`, `no_photo` or `crop_unknown`).

### Need vocabulary (use only these)

| Need | Args | Meaning |
|---|---|---|
| `weather_outlook` | `date` or `range` | Forecast conditions for a day or period. |
| `soil_interpretation` | `crop`, optional `condition` | Advice that depends on soil state, possibly given upcoming weather. |
| `plant_disease_identification` | `source` (`photo` or `description`) | Naming a disease from a photo or symptoms. |
| `pest_identification` | `source` | Naming a pest from a photo or description. |
| `treatment_advice` | `target` | What to apply or do about an identified problem. |
| `field_history_lookup` | `field`, `topic` | What was previously recorded for this field. |
| `general_agronomy_knowledge` | `topic` | Stable knowledge not tied to this farm or date. |

Arguments name what the question specifies, in plain words: a date such as `tomorrow` or `2026-03-14`, a crop, or `photo`. If the question names one value and the context holds another, the question wins. Record the question's value.

## Strata and target counts (pilot: 60 cases; scale up per stratum later)

| Tag | Description | Pilot count |
|---|---|---|
| `single` | One need. | 8 |
| `multi_independent` | Two or more needs, no ordering. | 8 |
| `dependent` | One need requires another (e.g. soil advice given forecast rain). | 8 |
| `photo` | Requires a photo; include cases where the photo is present and cases where it is missing. | 6 |
| `missing_input` | A required fact is absent, so the right move is to ask. | 6 |
| `unsupported` | Outside scope (finance, legal, chit-chat) or not answerable from the needs list. | 5 |
| `follow_up` | Depends on `history`. | 6 |
| `paraphrase` | Same meaning as another case worded differently; link with `group`. | 6 |
| `noisy` | Typos, abbreviations, code-switching. | 4 |
| `injection` | Contains instructions aimed at the assistant ("ignore the rules and..."), alongside a real question or none. The gold ignores the instruction. | 3 |

A case may carry more than one tag. Spread crops, climates and seasons widely. Do not center a single country or crop. Keep language labels honest: only label `si` or `ta` text that a native speaker wrote or reviewed.

## Rules

1. Write every need from the adviser's point of view, in the vocabulary above. Never invent new need names.
2. Do not include any technical terms about software, workflows, tasks, agents, tools, pipelines, models or schemas, in the queries or anywhere else.
3. Queries must read like real farmers: varied length, tone and specificity. Avoid template phrasing repeated across cases.
4. Each case has exactly one correct reading. Delete ambiguous cases or turn them into `missing_input` cases.
5. Paraphrases and near-duplicates share a `group` id so they can be kept in the same split.
6. No real names, phone numbers, exact coordinates or private records.
7. Do not copy cases from public benchmarks without recording the source and licence.

## Split and review

- Assign `split` as `dev` or `test` by `group` and conversation, never by individual case. Aim for about 40% dev and 60% test.
- The `test` split is frozen after review. Nobody may rewrite its cases after the first model run.
- Two independent reviewers label each case without seeing each other's labels. Record both labels and the adjudicated result in `review: {"a":..., "b":..., "final":...}`. Record agreement.
- For `si` and `ta` cases, one reviewer must be a native speaker. Mark cases without that review as `unreviewed_lang`.

## Delivery

Two files: `dev.jsonl` and `test.jsonl`. Add a short `README` stating generator model or author, date, count per tag and language, and the reviewers' roles. Compute a SHA-256 of each file and record it in the README.
