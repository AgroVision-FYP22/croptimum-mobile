# ADR 0012: the trained model writes the whole plan

Status: implemented, and the default since [ADR 0013](0013-qwen3-and-planner-v1.md), which also describes its adapter, planner v1. Date: 22 December 2026.

## Context

The architecture says the Planner proposes a task graph and the runtime decides whether it runs. Since [ADR 0009](0009-topic-planner.md) the local model only names topics or operations, and code links them. A new agent that uses another agent's result therefore depends on rules in code, and the model never shows whether it can plan.

## Decision

`WholePlanSlmPlanner` asks for the whole plan in one call and one line. The prompt lists the operations with their signatures; the user part lists the filled inputs and the message.

```
- weather.forecast(Location, Date) -> Forecast: Forecast rain and temperature for a place and a day.
...
INPUTS: question:Question, location:Location "Kandy", date:Date
MESSAGE:
Will it rain in Kandy tomorrow?
PLAN: weather.forecast(location, date)
```

An argument is an input name, `@n` for the result of the n-th operation in the reply, `-` for an optional input left empty, or `?` for a required input that is missing. `none` means that no operation fits. A plan has at most four operations.

1. **The list is generated from `declaredOperations`.** It uses each operation's id, port types, output type and summary, so an agent needs no Planner text of its own. It follows what the app declares, not what is ready, so the text before the message is the same in every turn and can be cached.
2. **The model proposes; code checks three times.** The grammar allows only listed operations, filled inputs of the right type and earlier tasks. The planner then refuses a reply whose `@n` has the wrong type. `PlanValidator` checks the resulting proposal like any other.
3. **What a turn cannot run is left out and named to the farmer.** An operation that must have its result goes too; one that could only use it runs without it. A repeated task runs once.
4. **A missing required input is asked for** when the turn has a slot for it. If it has none, the operation counts as not covered.
5. `none` is final, and an invalid reply, failure or timeout uses the keyword plan, as in ADR 0009.

`PlanningInput.sourceText` is new and optional: the farmer's own words for a value, shown in quotes. They let the model tell two inputs of one type apart.

Turn it off with `--dart-define=CROPTIMUM_WHOLE_PLAN_PLANNER=false`. It cannot be combined with `CROPTIMUM_TRAINED_PLANNER`, because each adapter knows one format only. The mode takes effect only when the Planner's adapter is ready ([ADR 0011](0011-role-lora-adapters.md)). Nothing can tell which format an adapter file was trained on, so the switch must match the file.

## Prompt wording

On 22 December 2026 the instructions and the operation summaries were compared on a Mac, using generated questions about the app's operations and the adapter of ADR 0009. Rewriting the instructions as rules, moving them before the list, shortening them or adding an example made no measurable difference, so the wording of `plan-v1` stays. Clearer summaries of the pest and soil operations got 37 of 60 plans right instead of 30, and 42 of 90 instead of 39 on a second set. That gain is small and was not measured again for planner v1.

## Limits

- **Without its adapter this mode is unusable.** On a Mac with a similar 4-bit file, the bare model got 6 of 120 generated plans right and the right agents for 1 of 84 kit questions. With the adapter of ADR 0009, trained on another format, it was 55 of 120 and 70 of 84.
- The type check cannot tell two results of the same type apart, such as the forecasts of two places.
- Every value read from the message carries its words, since 24 December 2026 also the date ([ADR 0010](0010-message-reader.md)).
- A district also fills the fertilizer conditions. The prompt then shows that slot without words, as in training, because the location already shows them.
- A turn holds one value for each slot, so a question about two places still asks which one.
- A live run of twelve questions ([how to repeat it](../../evaluation/slm/planner_eval/README.md)) showed that the flow works from message to answer, but the Synthesizer, on the bare model, sometimes leaves findings out and the Judge still answers `PASS`. For a photo and a weather question the whole forecast was missing. See [ADR 0007](0007-slm-finalization.md) for that stage, which now delivers the checked text when the rewording loses something.
- No agent in the app consumes another's result yet. The path is tested with a made-up agent.
- `pest.lookup` needs a pest name, which the message reader fills since 24 December 2026. Without one the adapter is trained to choose `pest.identify`.
- The wording and grammar are the training format `plan-v1`. Changing them needs a new adapter. Changing an operation or adding an agent needs a new measurement.
