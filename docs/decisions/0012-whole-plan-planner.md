# ADR 0012: the trained model writes the whole plan

Status: implemented behind a switch, off by default. Its adapter has not been trained yet. Date: 22 December 2026.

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

Build with `--dart-define=CROPTIMUM_WHOLE_PLAN_PLANNER=true`. It cannot be combined with `CROPTIMUM_TRAINED_PLANNER`, because each adapter knows one format only. The mode takes effect only when the Planner's adapter is ready ([ADR 0011](0011-role-lora-adapters.md)). Nothing can tell which format an adapter file was trained on, so the switch must match the file.

## Limits

- **Without its adapter this mode is unusable.** On a Mac with a similar 4-bit file, the bare model got 6 of 120 generated plans right and the right agents for 1 of 84 kit questions. With the adapter of ADR 0009, trained on another format, it was 55 of 120 and 70 of 84.
- The type check cannot tell two results of the same type apart, such as the forecasts of two places.
- The date does not carry its words yet. The place, crop, area, conditions and soil test do.
- A district also fills the fertilizer conditions. The prompt then shows that slot without words, as in training, because the location already shows them.
- A turn holds one value for each slot, so a question about two places still asks which one.
- No agent in the app consumes another's result yet. The path is tested with a made-up agent.
- `pest.lookup` needs a pest name, and nothing reads one from a message. The adapter is trained to choose `pest.identify` then.
- The wording and grammar are the training format `plan-v1`. Changing them needs a new adapter. Changing an operation or adding an agent needs a new measurement.
