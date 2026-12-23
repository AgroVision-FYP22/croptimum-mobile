# Planner benchmark

From the workspace root, run the scripted benchmark smoke cases.

```text
dart run evaluation/slm/run_smoke.dart
```

This verifies the harness with four fixture prompts in English, Sinhala, Tamil, and mixed English and Sinhala. The responses and token counts in this run are scripted. Use a model-backed adapter and a broader reviewed dataset for model selection.

To benchmark a candidate, supply a configured Local SLM Host, labeled cases, and a decoder for the evaluated proposal format to the runner. Include the device, model and quantization, native build and backend, context and thread settings, and prompt version in the run configuration. Instantiate a fresh host for each candidate and keep the same cases and decoding settings across comparable runs. Hold chat activity open to measure warm calls after the first load. Use a fresh host when measuring cold calls or a separate repetition.

The benchmark records first-pass format validity, operation selection, literal arguments, and dependency correctness separately. Two valid graphs with independent tasks in a different order score alike. The report identifies case and language and includes model load, queue, inference timings, token counts, and peak app memory where supplied. Missing measurements stay null. The report excludes the question and generated output.

The compact fixture decoder is an example for this smoke suite. Plug in the chosen Planner decoder once its format is finalized. The native adapter is responsible for production token counts and phase metrics. Physical Android resource measurements use the [integrated protocol](../../docs/research/evaluation.md).

To evaluate the shipped Planner on labelled questions with a served model, use the [Planner evaluation](planner_eval/README.md).

## Synthesizer wording

[synthesizer_eval](synthesizer_eval/README.md) measures how often the Synthesizer's wording is kept, why it is refused, and how long it takes.
