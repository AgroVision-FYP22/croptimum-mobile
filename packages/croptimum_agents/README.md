# Croptimum agents

A specialist implements registered operations over bounded inputs, using a short pipeline of tools. Return typed findings, missing information, uncertainty and evidence. The orchestrator commits accepted results. Keep inference optional inside worker operations where actual semantic reasoning adds value.

**Implemented:** `disease.lookup`. **Planned:** `disease.identify` and the modules below.

## Disease lookup

`DiseaseLookupWorker` (in `lib/src/disease/`) answers "tell me about disease X on crop Y" from the disease knowledge pack. It is fixed code with no language model, and it reads the pack only through the `DiseaseKnowledge` port from `croptimum_contracts`, so this package never imports the pack reader.

| Item | What it does |
|---|---|
| `DiseaseLookupWorker` | Validates the request, resolves the name, retrieves up to three passages for the aspect asked about, and returns a `Guidance` payload whose claims each cite document evidence. Every failure is a failed or cancelled `TaskResult` |
| `registerDiseaseWorkers` | Registers the disease workers in an `AgentRegistry`. It registers lookup only until `disease.identify` exists |
| `DiseaseGaps` | The gap codes for disease results. Five of them are reserved for `disease.identify` |
| `EvidenceBuilder`, `excerpt` | Turn passages and distinctions into claims and evidence, cutting text to the 512-character limit. Internal; `disease.identify` will share them |

Reference guidance is cited as `dated`, never `current`. A pack that no expert has reviewed gives a `partial` result with the gap `disease.unreviewed_source`. Optional multi-passage extraction with a language model is still planned.

Unexpected exceptions are reported to a `DiagnosticSink` from `croptimum_agent_runtime`. An entry names the error's type and never its message.

| Planned module under `lib/src/` | Implementation guide |
|---|---|
| `disease/` (identify) | Separate leaf-photo identification from named-condition lookup. Check image suitability and supported crop, then retrieve guidance for supported candidates. |
| `pest/` | Identify a supported pest or group from a suitable photo, or look up a named pest. Preserve uncertainty and the supported label granularity. |
| `soil/` | Resolve the field or region and retrieve measurements or reference guidance. Keep observed values, map estimates, depths and units distinguishable. |
| `weather/` | Resolve the location and requested time, select an applicable forecast or dated snapshot, and return structured conditions with source freshness. |
| `history/` | Fetch relevant authorized prior results and confirmed facts. Treat unresolved hypotheses separately from facts. |
| `synthesis/` | Draft an answer from accepted findings, evidence references, and explicit gaps. |
| `judge/` | Evaluate the draft and return a verdict for the Workflow Executor. |

Test each operation with short fixtures and failure variants. Choose internal models, tools and thresholds when evaluating each worker. Keep shared worker lifecycle and registry logic in [agent runtime](../croptimum_agent_runtime/README.md).

## Provisional synthesis and Judge guidelines

**Synthesizer.** Use deterministic templates when they can answer the request from the accepted findings. Allow one bounded SLM call when answering requires interpretation across findings and the available evidence supports it. Report missing evidence as a gap.

**Judge.** Run deterministic checks on every draft for evidence references, freshness, required findings or explicit gaps, uncertainty, and applicable release rules. Use semantic review selectively when assessing a claim or its relationship to the findings requires interpretation. Return `PASS`, `REVISE` or `ABSTAIN` with enough detail for the Workflow Executor to act.
