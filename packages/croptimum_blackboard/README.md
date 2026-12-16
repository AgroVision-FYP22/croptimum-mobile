# Croptimum Blackboard

Share turn context, task state, structured findings, and evidence across workflow stages. Give workers read access to their declared inputs. The [Workflow Executor](../croptimum_orchestration/lib/src/workflow_executor/README.md) validates and commits accepted results.

`WorkflowStateStore` is the shared port declared in `croptimum_contracts`; Blackboard owns its concrete state and persistence implementations. `InMemoryWorkflowStateStore` provides synchronous, process-local state transitions for deterministic composition and tests. It is a reference implementation and loses state when the process exits. A durable SQLite adapter is still required for restart recovery; the SQL design in `docs/architecture/blackboard.sql` is a proposal and is not yet an implemented adapter.

Accepted `TaskResult`s carry an `outputDigest` so the store can assign a version to each task output. The task-runner boundary must compute this digest from a canonical typed serialization and verify it before commit; the in-memory store treats the digest as supplied metadata and does not calculate or cryptographically authenticate it.

## Store findings once

Keep active state in memory and use SQLite for the state needed after a restart. Store one compact record per accepted result version, with its typed finding, consumed input versions, and evidence references. Keep large assets such as photos in private files and store their references. Keep derived state such as the ready queue in memory.

Version independently consumed inputs such as crop, field location, and forecast date. A turn revision identifies the active workflow. The [Dependency Engine](../croptimum_orchestration/lib/src/dependency_engine/README.md) uses each task's declared input bindings and versions to decide which results need to be recomputed.

## Replace the active result on a rerun

Each task has at most one active accepted result in a revision. When a correction makes a result stale, exclude it from the new revision's active view. Once the rerun succeeds, commit the new result version, its consumed input versions, and its active reference together. Check the revision, attempt, and input versions at commit time to reject late results from superseded attempts.

The task snapshot's active-result revision identifies the source revision of a carried-forward result. This lets the current workflow use a verified earlier finding while preserving the original attempt correlation for provenance.

Keep earlier versions available while a previous answer still references them. An unaffected task can carry its existing result reference forward if it passes the reuse checks. If a required result stays unavailable, its consumers stay blocked and synthesis and Judge receive the settled gap.

Build each SLM prompt from the inputs and active results required for that role. Include the values, units, freshness, uncertainty, and evidence references relevant to the task. Resolve supporting excerpts when needed. Repeated reruns replace the active reference, so previous versions do not accumulate in the current prompt.

## Forecast correction example

A farmer asks whether rain will affect field preparation for tomatoes and also asks about early blight. In the [field-review plan](../../docs/contracts/field-review.json), Weather supplies Soil's forecast, while Disease lookup runs on an independent branch.

| Record | What it holds | Declared inputs consumed |
|---|---|---|
| `forecast_date@1` | 17 December | Farmer's request |
| `weather@1` | 12 mm of forecast rain for 17 December, issued at 07:00 on 16 December. Evidence `E1`. | Field location and `forecast_date@1` |
| `soil@1` | Field readiness is uncertain because current soil moisture is unknown. | Field location, crop, and `weather@1` |
| `disease@1` | Early blight lookup finding and evidence reference | Crop and disease topic |

If Soil needs an SLM call, its prompt can be this short.

```text
Assess field preparation for tomatoes on 17 December.
Forecast for this field is 12 mm of rain, issued 16 December at 07:00 [E1].
Current soil moisture is unknown. State what remains uncertain.
```

If the farmer says they meant 18 December, record `forecast_date@2`. Weather reruns and an accepted `weather@2` becomes active for the new revision. Soil reruns using that reference. The revised synthesis and Judge receive the current findings and can reuse `disease@1` if it remains valid. A previous answer can still resolve `weather@1` and its evidence.

Test correction during execution, duplicate replies, and recovery from an interrupted commit. Verify that each new prompt contains only the current result for the affected task and that earlier answers can still resolve their referenced evidence.
