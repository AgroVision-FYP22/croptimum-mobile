# Croptimum agents

A specialist implements registered operations over bounded inputs, using a short pipeline of tools. Return typed findings, missing information, uncertainty and evidence. The orchestrator commits accepted results. Keep inference optional inside worker operations where actual semantic reasoning adds value.

| Planned module under `lib/src/` | Implementation guide |
|---|---|
| `disease/` | Separate leaf-photo identification from named-condition lookup. Check image suitability and supported crop, then retrieve guidance for supported candidates. |
| `pest/` | Identify a supported pest or group from a suitable photo, or look up a named pest. Preserve uncertainty and the supported label granularity. |
| `soil/` | Resolve the field or region and retrieve measurements or reference guidance. Keep observed values, map estimates, depths and units distinguishable. |
| `weather/` | Resolve the location and requested time, select an applicable forecast or dated snapshot, and return structured conditions with source freshness. |
| `history/` | Fetch relevant authorized prior results and confirmed facts. Treat unresolved hypotheses separately from facts. |
| `synthesis/` | Draft an answer from accepted findings, evidence references, and explicit gaps. |
| `judge/` | Evaluate the draft and return a verdict for the Workflow Executor. |

`weather/`, `synthesis/`, `judge/` and the workflow side of `pest/` (an adapter over the existing agent) are implemented. Every agent joins through one `AgentRegistration`, and `defaultRegistrations()` is the only list: see [adding an agent](../../docs/guides/adding-an-agent.md). Read their guides: [Weather](lib/src/weather/README.md), [Synthesis](lib/src/synthesis/README.md) and [Judge and finalizer](lib/src/judge/README.md). The other modules are planned or owned elsewhere.

Test each operation with short fixtures and failure variants. Choose internal models, tools and thresholds when evaluating each worker. Keep shared worker lifecycle and registry logic in [agent runtime](../croptimum_agent_runtime/README.md).

## Offline Pest Agent

`pest.identify` consumes a local photo reference and an optional question. It checks the classifier score, nearest-reference class, cosine similarity and votes using the provisional thresholds from the INT8 evaluation. For supported candidates, it retrieves passages from the corresponding class profile. A low-scoring or uncertain photo produces a typed outcome and skips knowledge retrieval. A supported visual result can carry a separate evidence gap.

`pest.lookup` resolves an exact normalized common or scientific name and ranks passages for the optional question. IP102 group labels remain group labels. The worker uses no SLM and returns structured results without Blackboard writes. The app registers both operations for direct dispatch from the structured Pest Analysis screen. The shared workflow executor and delegated dispatch are future integration points.

### Blackboard record and synthesis input

When these operations are wired into the workflow, the Executor validates the `PestResult` and commits it with its task metadata and the input versions it consumed. For photo identification, the finding carries the outcome and the supported pest ID or ranked candidates. For a named lookup, it carries the outcome and the resolved pest ID when available. Both carry references to any supporting passages and an explicit gap when evidence is missing. The record can retain classifier scores for evaluation. Evidence records hold the source, pack version, passage locator and retrieval time. [Blackboard storage and prompt selection](../croptimum_blackboard/README.md#select-inputs-for-the-synthesizer)

The prompt builder selects the active finding and the excerpts that answer the user's question. Include the pest's label, its identification uncertainty and any evidence gap. For an uncertain result, include alternative labels only if they help explain the ambiguity. A group-level identification stays at group level. Classifier scores, input versions and execution metadata stay available in the workflow record.

**Example.** A farmer uploads a photo and asks what damage the pest causes. The Blackboard records a supported black cutworm finding (IP102 ID `18`), the consumed `photo@2` and `pestQuestion@1`, and passage reference `E7`. The Synthesizer receives only the task-relevant view.

```text
Likely pest is black cutworm.
[E7] Larvae can clip young seedlings near the soil surface.
Source is the offline black cutworm profile.
```

## Synthesis and Judge

**Synthesizer.** `TemplateSynthesizer` writes the answer from accepted findings with fixed templates, in English, Sinhala and Tamil. Each line is produced with its claim, so the Judge checks structured claims and not wording. It uses no language model. A bounded model-written draft for requests that templates cannot answer is not implemented.

**Judge.** `DeterministicJudge` runs fixed rules on every draft for evidence, exact values, freshness, applicability and coverage of gaps, and returns `PASS`, `REVISE` or `ABSTAIN`. `ReviewStage` is the place for a later semantic reviewer, which could only make a verdict stricter. `DeterministicFinalizer` joins both behind the executor's `WorkflowFinalizer` port.

Sinhala and Tamil wording is a draft that a native speaker has not reviewed. Pesticide and dosage rules are not implemented because no template can produce such text yet.
