# Plan validation

Validate the Planner proposal deterministically before any task is dispatched. Decode it into shared types and check registered operation signatures, task identity, input types, dependency references, cycles and declared limits. Keep input bindings explicit so the runtime can track which results depend on them. Validation uses ordinary code and requires zero SLM calls.

Return structured issues so the executor can handle three different cases.

- **Invalid proposal.** Reject unknown operations, invalid references and cycles. Dropping an edge could change the analysis. The initial workflow stops before dispatch and uses no automatic SLM retry.
- **Missing user input.** When the operation is understood and needs a value such as the field location, ask for the missing value.
- **Currently unavailable capability.** A valid task can be temporarily infeasible. Placement and the executor handle that condition using the turn's mode and current resources.

A valid graph can still omit a user objective. Measure that separately in Planner tests with mixed-intent and multilingual requests. Test this component with malformed proposals and valid independent and dependent branches. Choose the input encoding alongside the Planner format.
