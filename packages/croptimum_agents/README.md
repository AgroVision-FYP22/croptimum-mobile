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

Test each operation with short fixtures and failure variants. Choose internal models, tools and thresholds when evaluating each worker. Keep shared worker lifecycle and registry logic in [agent runtime](../croptimum_agent_runtime/README.md).

## Provisional synthesis and Judge guidelines

**Synthesizer.** Use deterministic templates when they can answer the request from the accepted findings. Allow one bounded SLM call when answering requires interpretation across findings and the available evidence supports it. Report missing evidence as a gap.

**Judge.** Run deterministic checks on every draft for evidence references, freshness, required findings or explicit gaps, uncertainty, and applicable release rules. Use semantic review selectively when assessing a claim or its relationship to the findings requires interpretation. Return `PASS`, `REVISE` or `ABSTAIN` with enough detail for the Workflow Executor to act.
