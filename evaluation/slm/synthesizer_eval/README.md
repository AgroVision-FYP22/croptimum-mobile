# Synthesizer evaluation

Measures the step that rewords checked findings: how often the wording is kept, why it is refused, what it adds, and the time per call. `shipped` and `rewrite` run the real `SlmFinalizer` with its Judge; only the evidence gate is replaced, because the examples are already checked text.

## Run

Start a server; adapter scale 0 (the default here) keeps the Planner's adapter out:

```bash
llama-server -m MODEL.gguf --lora PLANNER_ADAPTER.gguf --jinja -c 8192 -np 2 --port 8094
```

```bash
dart run evaluation/slm/synthesizer_eval/synthesizer_eval.dart evaluation/slm/synthesizer_eval/cases/tune.jsonl shipped http://127.0.0.1:8094 OUT.jsonl
```

Replace `shipped` with `rewrite:PROMPT.txt` (another prompt), `each:PROMPT.txt` (one call per finding) or `opening:PROMPT.txt` (one sentence above the unchanged text). Time calls one run at a time.

## Examples

`cases/tune.jsonl` and `cases/unseen.jsonl` hold 25 checked texts each: one or two findings, partial results, warnings, sources, lime rates, long soil text. `build_cases.py` makes them from the shipped English messages and the real soil and pest packs. Map values, dates and forecasts are random, so they are not farming advice. The halves share no quoted passage, pest or crop table. Do not tune on `unseen.jsonl`.

The folder is not in git, because its texts quote the packs. Rebuild it with `build_cases.py`.

## Results, 23 December 2026

Bare Qwen3-0.6B Q4_K_M on a Mac, greedy decoding, the stricter check of [ADR 0007](../../../docs/decisions/0007-slm-finalization.md). "Reworded" means kept and at least one word in ten differs.

| Prompt | Tuning: kept | reworded | Unseen: kept | reworded | Median time per example |
|---|---|---|---|---|---|
| Shipped | 0 of 25 | 0 | 0 of 25 | 0 | 0.6 s |
| `p9`, best | 17 of 25 | 4 | 12 of 25 | 3 | 1.6 s, with the Judge |

- **The other prompts** kept 2 to 18 of 25 on tuning, but reworded at most 3. Prompts that keep the facts copy; prompts that reword lose or change facts.
- **The shipped prompt** kept 3 of 25 under the older check. One of the three had an invented fact.
- **One call per finding** kept 2 to 8 of 25 with the friendlier prompts, under an earlier version of the check.
- **An opening sentence** took about 0.6 s, but several were wrong, such as a pest that "successfully controlled pest populations".
- **The Judge** approved every wording that reached it, including the invented fact above.

## Limits

- 25 unseen examples give wide intervals: 12 of 25 is roughly 30% to 67%.
- The scores come from code. Nobody has rated how well the answers read. For a paper, let people score fresh examples.
- The check cannot see every wrong meaning, for example `low` given to another soil value.
- Times are from a Mac, not a phone.
