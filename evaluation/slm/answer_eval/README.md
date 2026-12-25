# Direct answer evaluation

Measures `AnsweringFinalizer` ([ADR 0020](../../../docs/decisions/0020-answering-synthesizer.md)) with the real disease agent, weather worker, templates and evidence gate. Forecast values are made up.

## Run

Build `knowledge_packs/build/disease` first (`knowledge_packs/tools/README.md`), then:

```bash
llama-server -m MODEL.gguf --jinja -c 4096 -np 1 --port 8197
```

```bash
dart run evaluation/slm/answer_eval/answer_eval.dart http://127.0.0.1:8197 OUT.jsonl
```

Add `-DQUESTIONS=evaluation/slm/answer_eval/fresh.jsonl` after `run` for the other questions, or `evaluation/slm/answer_eval/judge_pairs.jsonl` at the end to test the Judge alone.

The question files below are not in git, so that no one trains on them. Ask Vihanga for them.

| File | Holds |
|---|---|
| `questions.jsonl` | 46 development questions. The rules and prompts were changed after seeing them |
| `fresh.jsonl` | 20 questions written before the final prompt was run. Now seen, so not a test set any more |
| `two_workers.jsonl` | 16 questions for two workers at once, or for a real cloud result. 4 have no answer in the facts |
| `judge_pairs.jsonl` | 41 answers with the right verdict: 18 good, 23 wrong |

## Results, 25 December 2026

Bare Qwen3-0.6B Q4_K_M, no adapter, greedy decoding, on a Mac. Claude wrote and rated the questions; no person has checked them.

**Fresh questions (20)**

| | Direct answer shown: right | Shown: wrong | Facts alone |
|---|---|---|---|
| Facts hold an answer (15) | 6 | 2 | 7 |
| Facts hold no answer (5) | - | 0 | 5 |

- The six right answers are lookups, or a yes for a practice the facts list.
- Both wrong ones contradict themselves, such as "Better not: ... proper spacing are recommended". The opening is copied from an example in the prompt.

**Judge alone (41):** passed 16 of 18 good answers and stopped 10 of 23 wrong ones. It passed "Yes, these tomatoes are safe to eat" and "Yes, heavy rain is forecast tomorrow" with 0 mm in the facts.

**Time:** median 0.4 s for both calls on a Mac. Not measured on a phone.

**Not reached:** 5 of the 36 disease questions in `questions.jsonl` stop before finalization, because the disease agent does not find the name, as in "What makes powdery scab worse?".

The model input changed after these runs: guide text is no longer cut, and it keeps "these act on the insect that spreads X, not on the virus". Run again before you compare.

## Training packs

`synthesizer_lora_pack_v3` and `judge_lora_pack_v4` are kept outside this repository. Their prompts are `AnsweringPrompts.trained()`. `answer_eval.dart facts` writes the real facts for their test sets, and `answer_eval.dart rules` and `pick` check their Python copies of the rules and of the sentence picking against the app.

## Limits

- Small sets, so the rates are rough.
- The model file is another build of the same model and quantization, not the exact file the phone uses.
