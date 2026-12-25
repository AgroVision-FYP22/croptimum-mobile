# Placement messages (draft)

Status: **draft for agreement, 26 December 2026.** The phone's side of `POST /edge/plans` (section 1) is built behind a development switch ([ADR 0027](../decisions/0027-place-by-cost.md)). **The server does not have the route:** it answers 404 and the phone plans instead. Nothing else here is built. It serves [ADR 0025](../decisions/0025-cloud-planner.md) and [ADR 0027](../decisions/0027-place-by-cost.md). What the bridge does today is in [bridge.md](bridge.md).

Shared rules: camelCase, UTC times with three decimals, an absent optional is left out and never `null`. Login, consent, size limits, status codes and resends are those of `POST /edge/tasks`. **The server refuses unknown request fields, so it is always updated before the phone.**

## 1. A plan from the cloud: `POST /edge/plans`

```json
{ "v": 1, "turnId": "turn-1", "revision": 1, "requestId": "req-1",
  "deadlineAt": "2026-12-26T06:00:00.000Z",
  "question": "What is this, and will it rain in Kandy on Friday?",
  "locale": "en-LK", "today": "2026-12-26", "crop": "tomato",
  "inputs": ["photo", "question", "crop", "location", "date"],
  "operations": ["disease.answer", "weather.answer"] }
```

- `inputs` names what the phone has. The photo and the position are **never** sent, only that they exist. `crop` is optional.
- `today` is the phone's local date.

The reply repeats `v`, `turnId`, `revision` and `requestId`, and has **exactly one** of `tasks`, `missing`, `declined` and `error`:

```json
{ "v": 1, "turnId": "turn-1", "revision": 1, "requestId": "req-1",
  "tasks": [
    { "id": "t1", "op": "disease.answer", "question": "Which disease does the photo show?", "dependsOn": [] },
    { "id": "t2", "op": "weather.answer", "question": "Will it rain in Kandy on Friday?", "dependsOn": [] } ],
  "emergency": false,
  "producedAt": "2026-12-26T05:59:31.000Z", "implementationVersion": "planner-1" }
```

| Field | Meaning |
|---|---|
| `tasks` | 1 to 8 tasks, ids `t1` to `t8`, only operations from the request |
| `missing` | One input the farmer must give, such as `crop` |
| `declined` | `true`: no operation offered fits. The server's own reply text is not sent |
| `error` | As for a task |
| `emergency` | The server's safety check found a person in danger |

**Server.** Use the present Planner with its correction steps, not the model alone. Turn each `agent` and `sub_question` into an operation and a question, and `depends_on` from agent names into task ids. Drop agents whose operation was not offered. If none is left, decline.

**Phone.** Check the reply's identity, then build a `PlannerProposal` for `PlanValidator`.

> **Gap to close.** An input binding can only point at a turn input or another task's output, so a proposal cannot hold the task's question. Proposed: the client adds one turn input for each task, `planQuestion1` to `planQuestion8`, of the existing type `Question`, and binds the task's `question` to it. `PlanValidator` then needs no change, but the inputs it is given must include these.

## 2. Full agents as single tasks

Two operations on the present `POST /edge/tasks`. The envelope and the reply do not change.

| | `disease.answer` | `weather.answer` |
|---|---|---|
| Required | `question` | `question` |
| Optional | `photo`, `crop` | `location`, `date` |
| In the cloud | The full disease agent | The full weather agent |
| On the phone | `disease.identify` or `disease.lookup` | `weather.forecast` |

- The reply carries `findings` with evidence, and every amount comes from the official table. `payload` may be absent.
- A failed agent run is `failed` with an error. A missing place or date is a gap, never an answer.
- **The phone's trained Planner keeps its present operations and prompt.** Code joins its tasks into these two after planning.

**Reasons that allow one more run in the cloud** (first list, to be agreed): `disease.ambiguous_topic`, `disease.unknown_topic`, and for weather a missing date, several days or several places.

## 3. Usage: tokens and time

An optional `usage` in the reply of a plan, a task and a finalization, also when it ends in an error:

```json
"usage": { "modelCalls": 2, "tokensIn": 3400, "tokensOut": 210,
           "models": ["gemini-3.5-flash-lite"], "serverMs": 1240 }
```

- Counted for this request alone, with redrafts and failed model calls. The engine has one counter for the whole process today, which mixes requests that overlap.
- Chat models only; embedding calls are not included.
- No model call is `modelCalls: 0` and zero tokens. **If a count is not known, `usage` is left out,** never sent as zero.

## 4. The answer: `POST /edge/finalizations`

Unchanged in form, always **without** `stage`: the server writes, judges and may redraft once. Two additions:

1. `usage`, as above.
2. **Official products in a phone disease result.** `DiseaseFinding` gets the optional `treatments` that the phone already stores: `evidenceId`, `lines`, `total`, `note`, `forVector`, `sourceTitle`, `sourceDate`. The server looks up **its own** official rows for that crop and disease and writes only from those. The phone's lines are compared, never trusted. If they differ or no row exists, the server leaves the products out and marks the answer `partial`; it does not refuse the request.

Until the server has the second one, the policy must count "phone disease result with products, answer in the cloud" as not allowed.

## To agree

| # | Question | Proposed |
|---|---|---|
| 1 | Is the Synthesizer and Judge pair always at one site? | Yes |
| 2 | How does a cloud plan carry each task's question? | One extra turn input for each task |
| 3 | Does the cloud Planner see the position? | No, only that there is one. ADR 0025 would send it rounded |
| 4 | Who owns the dose in a cloud answer about a phone result? | The server's table |
| 5 | Longest wait for a cloud plan | 10 s, then the phone plans |
| 6 | Restart in the cloud (ADR 0026), or ask for a cloud plan? | Keep the restart until the simulator has compared them |
