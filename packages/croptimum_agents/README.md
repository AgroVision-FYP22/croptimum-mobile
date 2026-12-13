# Croptimum agents

A specialist implements registered operations over bounded inputs, using a short pipeline of tools. Return typed findings, missing information, uncertainty and evidence. The orchestrator commits accepted results. Keep inference optional inside worker operations where actual semantic reasoning adds value.

| Planned module under `lib/src/` | Implementation guide |
|---|---|
| `disease/` | Separate leaf-photo identification from named-condition lookup. Check image suitability and supported crop, then retrieve guidance for supported candidates. |
| `pest/` | Identify a supported pest or group from a suitable photo, or look up a named pest. Preserve uncertainty and the supported label granularity. |
| `soil/` | Resolve the field or region and retrieve measurements or reference guidance. Keep observed values, map estimates, depths and units distinguishable. |
| `weather/` | Resolve the location and requested time, select an applicable forecast or dated snapshot, and return structured conditions with source freshness. |
| `history/` | Fetch relevant authorized prior results and confirmed facts. Treat unresolved hypotheses separately from facts. |
| `synthesis/` | Assemble supported claims and identify gaps from specialist findings. Explore deterministic templates for straightforward cases and model-assisted synthesis for complex ones. |
| `judge/` | Check evidence, gaps and applicable release rules. Return `PASS`, `REVISE` or `ABSTAIN` with enough detail for the executor to act. Evaluate whether semantic review adds value. |

Test each operation with short fixtures and failure variants. Choose internal models, tools and thresholds when evaluating each worker. Keep shared worker lifecycle and registry logic in [agent runtime](../croptimum_agent_runtime/README.md).
