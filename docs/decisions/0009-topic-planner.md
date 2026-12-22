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

## Evidence

Qwen3-0.6B Q4_K_M, greedy, llama.cpp server on a Mac. Correct means exactly the right agents. The prompt was chosen on the tuning half; the check half was run once, after the design was fixed.

| Planner | Tuning half (42) | Check half (42) |
|---|---|---|
| Whole JSON plan (before) | 6 | 8 |
| One topic (now) | 37 | 32 |
| Keyword rules only, no model | 30 | 34 |
| One topic, then keywords when it declines (the Assistant) | 34 | 34 |

Pest is the weak topic: 7 of 18. The labels have not been reviewed, and whoever wrote the prompt had seen all 84 questions, so neither half is a clean test.

## Consequences

- On these questions the model is not clearly better than the keyword rules. Fine-tuning is the next step under consideration.
- The model no longer chooses inputs, dependencies or clarifications. Metrics for those now measure code.
- Results are sensitive to the wording and order of the topics and examples: shuffling the examples alone lowered the tuning score from 37 to 29. Re-run the evaluation after any change.
- Two-part questions depend on English cue words. Five of eight written for this purpose were planned completely.
- Planner cache measurements made with the old prompt do not describe the Assistant's new one.
- The keyword plan still runs when the model declines. It rescues some pest questions and wrongly answers some declined ones.
