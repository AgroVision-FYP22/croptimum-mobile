# ADR 0009: the local model names a topic; code builds the plan

Status: accepted for the Assistant, on evidence limited to 84 unreviewed English questions. Date: 22 December 2026.

## Context

The Planner asked the local model for a whole JSON task graph. With Qwen3-0.6B the grammar kept every plan well-formed, but the model chose Weather for almost every question. On the English originals of the evaluation kit it reached the right agents for 14 of 84.

## Decision

`TopicSlmPlanner` asks for exactly one topic from a fixed list (`plannerTopics` in `croptimum_agents`). Topics the app cannot serve, such as prices and plant disease, are named too, because a small model picks a named topic far more reliably than it answers "none". Code then:

1. picks the operation inside the topic from cue words;
2. adds a second topic only when a separate question in the message contains the keywords of exactly one topic;
3. binds inputs by type, adds the producers of consumed values, and lets the validator turn a missing input into a question (`proposeOperations`, also used by the keyword plan).

There is still one local planning call per turn, and its output is still checked before dispatch. The prompt before the farmer's message never changes, so all of it can be cached.

`SlmRequest.examples` carries answered examples as chat turns. In a comparison on the tuning questions they gave 37 of 42, against 33 when written into the system prompt.

On the phone, `llama_chat_apply_template` ignores Qwen3's `enable_thinking` option. The native code now adds the empty reasoning block itself when the model's template has that option. Without it the same prompt scored 12 of 42 instead of 37.

`LocalSlmPlanner` stays for the simulator and for the cache probes that use its prompt.

### Trained mode, off by default

`TrainedOperationSlmPlanner` sends the exact prompt and grammar of a LoRA adapter that was trained separately: no examples, a list of choices (10 today, no `other`), and an answer of `none`, one name, or two joined by "and". Build with `--dart-define=CROPTIMUM_TRAINED_PLANNER=true` to use it. Without the adapter this prompt performs badly, so it must stay off until the phone applies the adapter.

**The model decides the operations, two at most.** Seven choices keep the name and wording they were trained with. The trained `soil` line is replaced, in place, by four choices, one for each soil operation; the adapter was not retrained for them. Each choice is one operation or a subject the app has none for, and no cue words are used.

**The list comes from the agents.** An operation's planner name and description are the `plannerLabel` of its `OperationSpec`, in the agent's own registration file. `trainedPlannerChoices` lists every operation the app declares (`declaredOperations`), in registration order, plus a short list of subjects no agent serves yet. An operation declared with the name of such a subject takes over its line, in the same position. With the mode on, the app builds the text once at startup, and a repeated or badly formed name stops the assistant from starting.

The list follows what the app declares, not what is ready. A missing pack, the mode, connectivity and permissions do not change it, so the cached prefix stays valid and the farmer is told that a part of the question cannot be answered.

The adapter was trained on lists of at most 10 lines. After adding an agent, measure the accuracy again. The prompt still says "topics", because the adapter was trained on that word.

**Code decides everything else:** inputs, dependencies, which operations this turn allows, and clarification. [ADR 0012](0012-whole-plan-planner.md) prepares a later adapter that proposes input bindings and dependencies too.

- The whole message is sent once. Both operations go into one plan, also when one agent has both.
- The list of choices is the same in every turn, so the prompt before the message can be cached. A choice without an operation, or whose operation this turn does not allow, is named to the farmer in the answer's notice, and an otherwise complete answer is shown as partial. The planner reports such choices through a callback, so `PlannerProposal` is unchanged. The notice is not stored with the turn, which the durable store records as completed.
- An operation whose required input is empty, such as a photo or a crop, makes the app ask for it. `soil.test` cannot do that yet: the turn has no slot for a soil test, and a clarification must name a known slot. It is reported as not covered until the slot exists.
- `none`, or only choices without an available operation, is final: the keyword rules do not overrule it. An attached photo is still identified, and a photo without words skips the model. A missing model, failure, timeout or invalid output still uses the keyword plan.
- Changing the prompt, or a label or the registration order, needs a new measurement and possibly a new adapter.

**Not implemented:** nothing in the native runtime loads an adapter. That code must apply the adapter to Planner calls only, because Synthesis and the Judge share the model, and must count the adapter as part of the checkpoint identity, because a cached prefix computed without it is wrong with it.

The phone's prompt differs from the training text in one case: the native code breaks up `<|` inside a message, so that a farmer's text cannot forge a chat turn.

The native code used to put a BOS token before every prompt. It now does so only when the model's `add_bos_token` setting or its chat template asks for one. Qwen3's do not, so its prompts lose that token; saved prefixes made with it no longer match and are rebuilt. LFM2's template begins with `bos_token`, so its prompts should not change.

## Evidence

Qwen3-0.6B Q4_K_M, greedy, llama.cpp server on a Mac. Correct means exactly the right agents. The prompt was chosen on the tuning half; the check half was run once, after the design was fixed.

| Planner | Tuning half (42) | Check half (42) |
|---|---|---|
| Whole JSON plan (before) | 6 | 8 |
| One topic (now) | 37 | 32 |
| Keyword rules only, no model | 30 | 34 |
| One topic, then keywords when it declines (the Assistant) | 34 | 34 |

The trained mode with its adapter (`planner_general`) and the 10 choices, measured the same way, reached the right agents for 39 of 42 and 35 of 42: 74 of 84. This scores the agent of the operations the model chose. Two of the 74 chose `soil.test`, which the app cannot plan yet. Whether the chosen soil operation is the right one was not scored.

Pest is the weak topic of the one-topic planner: 7 of 18. The labels have not been reviewed, and whoever wrote the prompt had seen all 84 questions, so neither half is a clean test.

## Consequences

- On these questions the model is not clearly better than the keyword rules. Fine-tuning is the next step under consideration.
- The model no longer chooses inputs, dependencies or clarifications. Metrics for those now measure code.
- Results are sensitive to the wording and order of the topics and examples: shuffling the examples alone lowered the tuning score from 37 to 29. Re-run the evaluation after any change.
- Two-part questions depend on English cue words. Five of eight written for this purpose were planned completely.
- Planner cache measurements made with the old prompt do not describe the Assistant's new one.
- The keyword plan still runs when the model declines. It rescues some pest questions and wrongly answers some declined ones.
