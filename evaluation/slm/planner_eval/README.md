# Planner evaluation

Tools for the Planner part of section 7 of the [evaluation plan](../../../docs/research/journal-evaluation-and-development-plan.md). They run the app's own Planner code against a model served by llama.cpp (`http_slm_inference.dart`).

The labelled questions, the scoring script and the reports are outside this repository, in the `planner_eval_v2` folder. The latest result is in [ADR 0013](../../../docs/decisions/0013-qwen3-and-planner-v1.md#why-planner-v1).

A served model measures accuracy. Time, timeouts, memory and energy need the phone. The grammar allows only known operations and inputs, so a high rate of valid plans is expected.

## The evaluation kit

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

`apps/mobile/test/full_pipeline_live_test.dart` does the same for the app as it is now, in answering mode: the weather and disease agents, the real disease pack and leaf-photo model, and all three adapters. Give the adapters in the order Planner, Synthesizer, Judge, and use the phone's own model file:

```bash
llama-server -m MODEL.gguf --lora planner-v2.gguf --lora synthesizer-v1.gguf --lora judge-v1.gguf --jinja -c 4096 -np 1 --port 8093
```

```bash
cd apps/mobile && TFLITE_LIB_PATH=LIBTENSORFLOWLITE_C CROPTIMUM_LIVE_MODEL=http://127.0.0.1:8093 CROPTIMUM_LIVE_PACKS=FOLDER CROPTIMUM_LIVE_PHOTOS=PHOTOS flutter test test/full_pipeline_live_test.dart
```

`FOLDER` holds `packs/disease` and `models/disease`, as on the phone. Without `CROPTIMUM_LIVE_PHOTOS` the photo questions are left out. `CROPTIMUM_LIVE_BACKEND`, `CROPTIMUM_LIVE_EMAIL` and `CROPTIMUM_LIVE_PASSWORD` also use a cloud; photos are never sent to it.

The same file can run every pair of Synthesizer and Judge site ([ADR 0024](../../../docs/decisions/0024-choose-synthesizer-and-judge-site.md)). Add `CROPTIMUM_LIVE_SITES=true` and `--plain-name 'each site judges each site'`; it needs a backend whose engine has `EDGE_SPLIT_FINALIZATION_ENABLED=true`. Each line that starts with `SITES` is one question and pair, as JSON. It fails when a chosen site was unavailable, and never because of a verdict.

`apps/mobile/test/planner_eval_live_test.dart` plans each development question of the separate `planner_eval_v2` set three ways: with the labelled inputs, as a whole assistant turn that reads the inputs itself, and with the keyword plan. It records the model's reply, the Plan Validator's result and the reason for any fallback, and refuses the test questions unless `CROPTIMUM_PLANNER_EVAL_FINAL` is `yes`, which needs reviewed labels, or `unreviewed`, whose result must be reported as preliminary. The set's own `final_run.py` sets it. The agents are fakes. The set lies outside this repository, with the scoring script and the report.

```bash
cd apps/mobile && CROPTIMUM_LIVE_MODEL=http://127.0.0.1:8096 CROPTIMUM_LIVE_PACKS=FOLDER CROPTIMUM_PLANNER_EVAL=dev.jsonl CROPTIMUM_PLANNER_EVAL_OUT=OUT.jsonl flutter test test/planner_eval_live_test.dart
```
