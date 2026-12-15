# Croptimum agents

A specialist implements registered operations over bounded inputs, using a short pipeline of tools. Return typed findings, missing information, uncertainty and evidence. The orchestrator commits accepted results. Keep inference optional inside worker operations where actual semantic reasoning adds value.

**Implemented:** `disease.lookup` and `disease.identify` (with uncalibrated public-model scores). **Planned:** the modules below, and calibration of the identify gate.

## Disease lookup

`DiseaseLookupWorker` (in `lib/src/disease/`) answers "tell me about disease X on crop Y" from the disease knowledge pack. It is fixed code with no language model, and it reads the pack only through the `DiseaseKnowledge` port from `croptimum_contracts`, so this package never imports the pack reader.

| Item | What it does |
|---|---|
| `DiseaseLookupWorker` | Validates the request, resolves the name, retrieves up to three passages for the aspect asked about, and returns a `Guidance` payload whose claims each cite document evidence. Every failure is a failed or cancelled `TaskResult` |
| `registerDiseaseWorkers` | Registers both disease workers in an `AgentRegistry`. It is `async` because the identify worker's `requiredModels` comes from the analyzer's `coverage()` |
| `DiseaseGaps` | The gap codes for disease results |
| `EvidenceBuilder`, `excerpt` | Turn passages and distinctions into claims and evidence, cutting text to the 512-character limit. Internal; both workers share them |

Reference guidance is cited as `dated`, never `current`. A pack that no expert has reviewed gives a `partial` result with the gap `disease.unreviewed_source`. Optional multi-passage extraction with a language model is still planned.

Unexpected exceptions are reported to a `DiagnosticSink` from `croptimum_agent_runtime`. An entry names the error's type and never its message.

## Disease identification

`DiseaseIdentifyWorker` identifies a likely disease from a leaf photo for tomato, potato or capsicum. It is fixed code with no language model, and it reaches the classifier and the pack only through the `LeafImageAnalyzer` and `DiseaseKnowledge` ports from `croptimum_contracts`. It has no text input besides the crop, so a text hypothesis never produces a diagnosis.

| Item | What it does |
|---|---|
| `DiseaseIdentifyWorker` | Checks the photo, scores it for the crop, gates the result and attaches guidance (accepted disease), a distinguishing note (uncertain) or a gap. Every failure is a failed or cancelled `TaskResult` |
| `gateFor`, `DiseaseGateConfig` | The pure gate: below `rejectBelow` is out of scope; accepted needs the top score at least `acceptMin`, a lead of at least `marginMin` and a good photo; anything else is uncertain. A degraded photo is never accepted |

The scores come from a public PlantVillage model and are rankings, not probabilities (decision D16). The thresholds are placeholders with `calibrated: false`, so every result carries the gap `disease.uncalibrated_scores` and none is `ok`. A result is `ok` only when the answer is accepted, has what it needs, comes from a reviewed pack and the configuration is calibrated. In phase 1 nearly every result is `partial` with explicit gaps, which is intended. Calibration is planned for M22.

An accepted pest class (spider mites) sets `pestSuspected` and attaches no disease guidance. A crop the model does not cover, or a photo that was rejected, gives a `partial` out-of-scope result with a gap, never an error. No pesticide content can enter a result: the pack leaves `chemical_control` out and the payload has no field for it.

| Planned module under `lib/src/` | Implementation guide |
|---|---|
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
