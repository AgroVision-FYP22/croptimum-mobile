# Planner evaluation

Measures the Planner part of section 7 of the [evaluation plan](../../../docs/research/journal-evaluation-and-development-plan.md): valid first plans, task selection, bindings, dependencies, clarification, declines and keyword fallback. It runs the shipped prompt, grammar, decoder, `PlanValidator` and operation specs against a model served by llama.cpp.

Status: tested with scripted replies and a six-case Qwen3-0.6B plumbing run. No model has been measured on a reviewed dataset.

## Run

Start the server with one slot and the phone's context size. A computer or a Colab GPU gives the same kind of result; see `colab_runner.ipynb` for Colab.

```bash
llama-server -m MODEL.gguf --jinja -c 2048 -np 1 --port 8080
```

From the workspace root, check the setup with the six smoke cases:

```bash
dart run evaluation/slm/planner_eval/planner_eval.dart --dataset evaluation/slm/planner_eval/smoke.jsonl --model-file MODEL.gguf --out results/smoke
```

The smoke cases were written by someone who knows the operations. Use them to check plumbing and never report their scores.

Each run writes `manifest.json` (commit, dataset and model hashes, server build, decoding, catalog), `results.jsonl` and `summary.json` to a new directory. It never overwrites one. Test cases run only with `--held-out yes`, a clean working tree and an agreed review on every case.

## Catalogs

| `--catalog` | Operations | Use |
|---|---|---|
| `weather` | Weather | A phone without the Pest bundle |
| `shipped` (default) | Weather, Pest | The app's behaviour with the Pest bundle |
| `controlledSoil` | Shipped plus a synthetic Soil operation | Dependencies. Label it a controlled condition. |

No shipped operation consumes another's output, so only `controlledSoil` can test dependencies. The app never offers that catalog.

## Reading the results

- The grammar limits output to known operations and slots, so `validFirst` is high by construction. `outcomeCorrect` carries the information.
- `keywordFallback` applies the app's rule (no usable plan from the model) without a deadline. On a phone, timeouts add to it.
- Accuracy here describes the model on this server. Latency, timeouts, memory and energy need the phone.
- Intervals resample groups and appear only with at least 8 groups.

Scoring rules and the private label mapping are in [gold-to-operation-mapping.md](../../../docs/research/planner-eval/gold-to-operation-mapping.md).

## Planner choice and the evaluation kit

`planner_eval.dart` runs the Assistant's topic Planner. Pass `--planner graph` for the older JSON planner, which the `controlledSoil` catalog needs.

`kit_routing.dart` scores which agents a question reaches, on the English originals of the separate `croptimum-eval-kit` dataset:

```bash
dart run evaluation/slm/planner_eval/kit_routing.dart KIT_JSONL tune topic http://127.0.0.1:8091
```

The second argument picks a half of the questions and the third a planner: `topic`, `trained`, `plan`, `graph` or `keywords`. `plan` is the whole-plan Planner of [ADR 0012](../../../docs/decisions/0012-whole-plan-planner.md) and needs a server started with its own adapter. `trained` needs a server started with the Planner's adapter (`llama-server -m MODEL.gguf --lora ADAPTER.gguf --jinja -c 2048 -np 1 --port 8091`) and prints the operations the model chose; one marked `(not planned)` counts for its agent, but the app could not run it. The labels are not yet reviewed and both halves have been looked at, so use the numbers to compare designs, not as a reported result. Earlier turns in a multi-turn item are not sent. The recorded comparison is in [ADR 0009](../../../docs/decisions/0009-topic-planner.md).

## The whole flow with a real model

`apps/mobile/test/whole_flow_live_test.dart` asks twelve questions through the real turn service: message reader, whole-plan Planner, validation, agents, Synthesizer and Judge. The weather is live and the soil packs are real; only the photo model and its pest knowledge are fakes. It is skipped unless both variables are set:

```bash
llama-server -m MODEL.gguf --lora PLANNER_ADAPTER.gguf --jinja -c 4096 -np 1 --port 8093
```

```bash
cd apps/mobile && CROPTIMUM_LIVE_MODEL=http://127.0.0.1:8093 CROPTIMUM_LIVE_PACKS=FOLDER flutter test test/whole_flow_live_test.dart
```

`FOLDER` holds `packs/soil` and `packs/soil_map`, as on the phone. The test applies the adapter to the Planner only. It fails when a turn fails or says nothing; read the printed plans, answers and lost numbers yourself, because a passing run does not mean the answers are right.

## The evaluation set through the app's code

`apps/mobile/test/planner_eval_live_test.dart` plans each development question of the separate `planner_eval_v2` set three ways: with the labelled inputs, as a whole assistant turn that reads the inputs itself, and with the keyword plan. It records the model's reply, the Plan Validator's result and the reason for any fallback, and refuses the sealed test questions unless `CROPTIMUM_PLANNER_EVAL_FINAL=yes` is set and every label is reviewed. The set's own `final_run.py` does that, once, from a clean commit. The agents are fakes. The set lies outside this repository, with the scoring script and the report.

```bash
cd apps/mobile && CROPTIMUM_LIVE_MODEL=http://127.0.0.1:8096 CROPTIMUM_LIVE_PACKS=FOLDER CROPTIMUM_PLANNER_EVAL=dev.jsonl CROPTIMUM_PLANNER_EVAL_OUT=OUT.jsonl flutter test test/planner_eval_live_test.dart
```
