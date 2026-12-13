# Dependency engine

Derive task readiness from validated input references and committed results. Record the versions each task consumed. When a user correction or new evidence changes an input, identify and rerun affected descendants and reuse independent results whose inputs and freshness still hold. Revalidate in-flight attempts before accepting their results.

Expose a read-only view of the remaining graph, ready tasks and fixed running or completed work for placement. Determine readiness from the operation's declared input contract.

- Keep a consumer blocked until accepted results are committed for its required dependencies. Retain a temporarily unavailable producer in the graph and reconsider its consumers on recovery. Independent branches can continue.
- Treat a missing optional input as compatible with readiness only if the operation explicitly supports its absence. Represent the absence explicitly in the input binding so the runtime can track what the task used.
- Report a settled branch's gap to the Executor for synthesis and the Judge. The required consumer remains blocked until its input is satisfied.

Keep workflow-result validity separate from KV compatibility. An unchanged specialist result can remain reusable while tokens from that result occur after a changed prefix in the synthesis prompt. Test a graph with independent weather and diagnosis branches, then a graph where soil interpretation actually consumes weather. Verify both against full replay with fixed inputs.
