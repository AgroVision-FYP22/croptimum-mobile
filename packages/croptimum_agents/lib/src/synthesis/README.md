# Synthesis

When an SLM host is supplied to the Assistant, `SlmFinalizer` first obtains a
checked template draft, then asks the shared model to produce an answer from
that draft. Its fixed instructions are eligible for the Synthesizer checkpoint.
The generated wording is not covered by the template's structured claim
checks. `lost_content.dart` compares it with the checked draft instead. When it
loses or changes a number, warning, source, amount list or direction, or adds a
word of substance, the checked draft is delivered; otherwise the semantic Judge
reviews it. With the bare Qwen3-0.6B the checked draft is delivered almost every
time: see `evaluation/slm/synthesizer_eval`.

`TemplateSynthesizer` writes the answer from accepted findings using fixed templates. It uses no language model, and the same inputs always give the same text.

It reads a `WorkflowSnapshot` and the settled gaps and returns a `Draft`: the answer text plus a list of claims. Each line of text is produced together with its claim, so text and claims cannot drift apart. The Judge then checks the claims, never the wording.

## What a claim holds

| Field | Meaning |
|---|---|
| `kind` | `fact` (what a source says), `caveat` (how old or limited a source is), `advice` (a recommendation to act), `limitation` (something missing) |
| `start`, `end` | Where the line sits in the text, in UTF-16 offsets |
| `citations` | Each cited evidence record, with the freshness and issue time the text tells the reader |
| `values` | Each number as an exact whole value, with its task, field, unit and evidence |

## Rules the Synthesizer follows

- A line that states a fact cites evidence and binds its numbers. Without evidence it writes a limitation instead.
- Every cited source has a caveat line that states its age: the issue time, or that the time is unknown.
- `current` and `dated` evidence shows its issue time. `unknown` says so. `expired` is not used at all.
- A missing value is a limitation line, never a zero.
- A task with no accepted result, or a result with no renderer, becomes a limitation line, never invented text.
- Numbers and dates use Latin digits in every language. Active names and units are not translated.

## Adding wording for another agent

Implement `FindingRenderer` for the agent's payload type, return `Fragment`s (a message key plus values) and add the messages to all three catalogs. A test checks that every catalog has the same keys and placeholders, and that all wording is in Unicode NFC.

## Languages

English, Sinhala and Tamil, chosen from the locale tag (`si-LK` gives `si`). A locale with no catalog falls back to English, and the draft records the fallback. **The Sinhala and Tamil wording is a draft: `reviewed` is false until a native speaker checks it.**

## Limits

At most 2,600 characters and 20 claims for each task in the plan, so a second question does not push out the first. Optional lines (the area-forecast note and sensor lines) are dropped first, last first. If a draft is still too long, the Judge refuses it.

## Cloud findings

A cloud result with `findings` is written by `FindingsRenderer`, whatever its payload is. `selectFindings` chooses what fits, and the Judge calls the same function for its dose rule. See [ADR 0021](../../../../../docs/decisions/0021-cloud-findings-and-model-facts.md).
