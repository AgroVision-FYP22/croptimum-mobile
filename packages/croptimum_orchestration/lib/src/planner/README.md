# Planner

The Assistant uses `TopicSlmPlanner`. The model names one topic from a fixed list, and code derives the operations, bindings, dependencies and any missing input ([ADR 0009](../../../../../docs/decisions/0009-topic-planner.md)). Topics and their examples come from `plannerTopics` in `croptimum_agents`.

`TrainedOperationSlmPlanner` uses the exact format of the Planner's LoRA adapter: no examples, and `none`, one or two choices. `TrainedPlannerPrompt` holds the fixed text and grammar and is built once per app start from `trainedPlannerChoices(declaredOperations)`, which reads the `plannerLabel` of every operation the app declares, installed or not. The model decides the operations; code still decides inputs, dependencies and clarification. It is off by default and needs that adapter, which was trained on lists of at most 10 lines, so measure again after adding an agent. The fixed wording must not be edited without training again; the ADR has the switch and the remaining native work.

`WholePlanSlmPlanner` lets the model write the whole plan in a short line format: operations, inputs and dependencies ([ADR 0012](../../../../../docs/decisions/0012-whole-plan-planner.md)). `WholePlanPrompt` is built once from the operations the app declares. It is off by default and needs its own adapter, which does not exist yet. `test/support/plan_format_cases.json` proves that its text and grammar equal the training code's.

`LocalSlmPlanner` asks the model for the whole task graph. The simulator and the cache probes still use it, and the rest of this page describes it.

The `LocalSlmPlanner` makes one bounded inference call through the shared `SlmInference` contract, using the Planner role and a JSON output constraint. It receives a turn-bound, mode-filtered operation catalog and visible input slot names/types/presence, then decodes a versioned JSON proposal. The decoder rejects oversized output, duplicate object keys, unknown fields and malformed bindings. The resulting proposal remains untrusted until `PlanValidator` accepts it. The app composition root supplies the shared Local SLM Host; orchestration depends on the contract, not the native runtime.

The current wire shape supports `dispatch` and a slot-based `clarify` response. Direct replies and structured app actions should use reviewed templates or build a plan through deterministic app logic; they are not free-form Planner prose.

For each free-text query in a phone-owned Mobile or Hybrid turn, use one local SLM call to interpret the request and propose the specialist tasks together. A structured app action already carries intent and can construct a plan directly. Keep input context focused on the current request, relevant field or image references, recent context needed for a follow-up and the registered operations. The same call can propose clarification if the user must supply an input.

Aim for short structured output. For example, `["p",["di"],["wf","tom"]]` could request photo diagnosis and tomorrow's forecast. `["p",["wf","tom"],["si","@0"]]` could request a soil interpretation that consumes the forecast. These examples illustrate the idea and have no committed wire format. Use operation signatures to supply known inputs and include explicit arguments where the question specifies a different field, date or condition. A short scoped qualifier can preserve information that the operation arguments cannot express.

Derive dependencies from input references. The runtime assigns internal identifiers, validates the graph and attaches synthesis and Judge stages when appropriate. Keep the generated proposal free of repeated IDs, placement choices, execution instructions, rationale and routine rewrites of the farmer's question.

Compare compact JSON with a small grammar on the target SLM and tokenizer. Measure generated tokens, time to a valid plan and coverage of all requested objectives. Include mixed-intent, multilingual, ambiguous and follow-up queries. Confirm that shorter plans preserve grounded inputs before choosing the format.
