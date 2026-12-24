# Judge and finalizer

With a configured SLM host, `SlmFinalizer` preserves the deterministic evidence
gate and follows a passing draft with an SLM Synthesizer and a separate semantic
Judge. If the generated answer loses a number or a sentence, the checked draft
is delivered without asking the Judge. Otherwise only an exact constrained
`PASS` permits the generated answer; failure,
timeout or an invalid verdict abstains. The Judge has its own fixed prompt and
checkpoint. Semantic review is fallible and has not yet been validated on
physical devices or against independent human assessments. See ADR 0007.

`DeterministicJudge` checks a `Draft` with fixed rules and returns `PASS`, `REVISE` or `ABSTAIN`. It reads and decides. It never launches work or changes workflow state, and it uses no language model.

`DeterministicFinalizer` joins the Synthesizer and the Judge behind the executor's `WorkflowFinalizer` port, which is the one call the executor makes at the end of a turn.

| Verdict | What the executor gets |
|---|---|
| `PASS` | The draft text as the final answer |
| `REVISE` | The task IDs to run again (a forecast that expired, evidence that does not cover the day) |
| `ABSTAIN` | A short reason in the user's language. When the answer is only limitations, the limitations are the reason |

The executor counts how many `REVISE` rounds are allowed. The Judge keeps no counter. A draft that only needs rewording is written again once at the new time, because a forecast can cross an age limit while the answer is being written. If it still fails, it is refused.

## Rules

The rules run in stages. A fault in the draft's structure stops the later stages, because they cannot trust it.

| Stage | Rule | Checks | If it fails |
|---|---|---|---|
| Shape | SHP-01 | Claims sit inside the text, in order, without overlap, not cutting a character | redraft |
| | SHP-02 | Not empty, within the size limits, unique claim IDs | redraft |
| | SHP-03 | The answer is in the requested language | redraft |
| Grounding | GRD-01 | Facts cite evidence, and every citation resolves to a real record | redraft |
| | GRD-02 | Claims rely only on tasks that have an accepted result | redraft |
| | GRD-03 | Every number equals the source value exactly, in the right unit. A number for a field the producer did not report is wrong | redraft |
| | GRD-04 | A number's evidence and task are ones the claim cites | redraft |
| Freshness | FRS-01 | The freshness the text states equals the freshness now | redraft |
| | FRS-02 | The issue time the text states is the evidence's own | redraft |
| | FRS-03 | Every cited source has a caveat that states its age | redraft |
| | FRS-04 | Advice rests only on evidence within 24 hours of issue | refresh the task |
| | FRS-05 | A forecast that has expired is fetched again | refresh the task |
| Applicability | APP-01 | The forecast evidence covers the whole local day | rerun the task |
| Coverage | COV-01 | A task with no result appears as a limitation | redraft |
| | COV-02 | Every settled gap is stated | redraft |
| | COV-03 | A partial result's gaps are stated | redraft |
| | COV-04 | A task with a result appears in the answer | redraft |
| | COV-05 | An answer of only limitations is refused, unless a task can be run again | abstain |
| | COV-06 | Every turn note (how an input was obtained, such as a place taken from a town name) is stated | redraft |

The Judge compares the structured fields of each claim (values, citations, kinds), never the wording, so every check works in English, Sinhala and Tamil.

## Checked verdicts

Each action must suit its target: `refresh` and `rerun` name a known task, `redraft` names the answer's wording, `ask` names an input. Any other combination becomes a refusal with rule `JDG-01`, not a guess.

## Adding another agent

Add a `PayloadView` for the agent's result type (how to read a field, its unit and the time span it describes) next to its `FindingRenderer`, and pass it in `JudgeConfig.payloadViews`.

## A later language-model reviewer

`ReviewStage` is the place for it. It runs only when every rule passed, and it may add problems but never remove them: it can ask to redraft or stop, and cannot ask for a task to run again. No reviewer is implemented.

Product and dose lines come from payloads that implement `VerbatimPayload`. `DOS-01` checks that each is in the answer word for word and that no banned pesticide is named ([ADR 0017](../../../../../docs/decisions/0017-doses-on-the-phone.md)).
