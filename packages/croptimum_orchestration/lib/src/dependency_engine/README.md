# Dependency engine

Use versioned inputs and a reverse dependency index for the first version. `DependencyEngine` is a pure deterministic component: it identifies ready tasks, reports blocked tasks and settled gaps, finds the work affected by a correction, and checks conservative result reuse eligibility. The [Workflow Executor](../workflow_executor/README.md) schedules that work and asks the Blackboard to commit accepted results. The engine never changes task state or writes results itself.

## Track inputs and readiness

Build the reverse index from the validated plan. Map each declared input source, such as a turn field or a task result, to the tasks that consume it. At dispatch, record the bound source and version for each declared input alongside the attempt and returned result. Keep operation inputs narrow so changes to unrelated turn context leave the task reusable. `analyzeCorrection` treats supplied changed slot names as authoritative and does not infer semantic equivalence from changed values. A changed slot that no task consumes affects nothing and is not an error. `assess` reports `dispatching`/`running` tasks as in flight (`inFlightTaskIds`), which are neither ready nor settled. A carried-forward result keeps the revision that produced it, so reuse chains across successive corrections as long as the previous revision still exposes that result for the task.

Expose a read-only view of the remaining graph, ready tasks and fixed running or completed work for placement. Determine readiness from the operation's declared input contract.

- Keep a consumer blocked until accepted results are committed for its required dependencies. Retain a temporarily unavailable producer in the graph and reconsider its consumers on recovery. Independent branches can continue.
- Treat a missing optional input as compatible with readiness only if the operation explicitly supports its absence. Represent the absence explicitly in the input binding so the runtime can track what the task used.
- Report a settled branch's gap to the Executor for synthesis and the Judge. The required consumer remains blocked until its input is satisfied.

## Apply a correction

1. For an accepted correction that keeps the same workflow, open a new revision with a new version of the corrected input. If the user's objective changes, consider a fresh plan and validate it before dispatch.
2. Look up the corrected input's direct consumers and walk the reverse index through their outputs to find downstream consumers. Mark affected results stale for the new revision and visit each affected task once, even if several paths reach it.
3. Carry forward unaffected committed results only when their recorded input versions, operation contract, evidence freshness, execution policy and permissions still hold. `analyzeCorrection` returns reuse candidates; the Executor and Blackboard must attach them to the new revision and recheck revision, attempt and input versions at commit time so a reply based on superseded inputs cannot enter the new revision.
4. Run synthesis and Judge on the revised findings and any settled gaps. Keep workflow-result validity separate from KV compatibility. Reused specialist findings may still require fresh inference state if earlier tokens in the synthesis prompt change.

This gives a conservative rerun set based on the declared dependencies. A downstream task can be rerun even if its producer returns an equivalent output. Consider actual-read tracking or output comparison later if evaluation shows that either would save meaningful work.

## Correction example

In the [field-review example](../../../../../docs/contracts/field-review.json), Soil consumes Weather's forecast. Disease lookup uses the crop and disease topic on an independent branch.

| User correction | Specialist work to rerun | Results to reuse if still valid |
|---|---|---|
| Changes the crop | Soil and Disease lookup | Weather |
| Changes the forecast date | Weather, then Soil | Disease lookup |
| Changes the disease topic | Disease lookup | Weather and Soil |

If the revised forecast cannot be obtained, Soil stays blocked. Synthesis and Judge receive the available Disease finding and the settled gaps for Weather and Soil.

Compare selective replay with full replay using the same corrected inputs and fixed sources. Check that findings, citations and gaps agree. Record which tasks ran, how much work was saved, and whether a delayed result from the previous revision was rejected.
