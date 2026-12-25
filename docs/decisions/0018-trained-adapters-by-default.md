# ADR 0018: trained adapters for all three roles by default

Status: in the code, on by default. **Since 25 December 2026** the app answers the question instead of rewording ([ADR 0020](0020-answering-synthesizer.md)), so it uses the three published files below and not the Synthesizer and Judge files in point 1. The project owner has not approved [ADR 0015](0015-synthesizer-adapter.md), which this builds on. Date: 24 December 2026.

## Decision

1. **All three roles use a trained adapter**, pinned by SHA-256 in `apps/mobile/lib/app/local_models.dart`. Each gets the prompt it was trained with:

   | Role | File | Prompt |
   |---|---|---|
   | Planner | `planner-v5-long.gguf` | long |
   | Synthesizer | `synthesizer-v2-short.gguf` | short |
   | Judge | `judge-v3-short.gguf` | short |

   | Now used | Trained as | Published in |
   |---|---|---|
   | `planner-v2.gguf` | planner v5, long | [mobile-planner-lora](https://huggingface.co/croptimum/mobile-planner-lora) |
   | `synthesizer-v1.gguf` | `synthesizer_lora_pack_v3` | [mobile-synthesizer-lora](https://huggingface.co/croptimum/mobile-synthesizer-lora) |
   | `judge-v1.gguf` | `judge_lora_pack_v4` | [mobile-judge-lora](https://huggingface.co/croptimum/mobile-judge-lora) |

2. **Until a file is published, it is copied by hand.** Its `url` is null. The download then installs the model and stops with an `UnpublishedFile` that names the file. To publish one, upload it and set its `url` at a fixed commit.
3. **Answers with doses are still never reworded** ([ADR 0017](0017-doses-on-the-phone.md)).
4. **Planner v1 stays the paper's baseline.** Build with `CROPTIMUM_PLANNER_ADAPTER_SHA256=d72b7ff522c797f528f736d0919094d147399caae1cba08fb214b833806a5eae` and copy that file by hand. `CROPTIMUM_FINALIZER_ADAPTERS=false` turns the other two pinned adapters off.

## Why these

On development questions, not the final test, with the phone's 4-bit file:

- **Planner v5, long prompt:** met all 11 marks set before training. On 203 new questions it planned 174 right, the short prompt 171 and planner v1 154. The difference between long and short could be chance (p = 0.12).
- **Synthesizer and Judge:** both prompts met all marks, and long was not clearly better than short, so the short one saves memory.

## On a phone

A Pixel 6 with a debug build ran 30 messages we had used before, once each, on 24 December 2026. 22 got an answer.

| | Planner v5 only | All three |
|---|---|---|
| Answers reworded | 0 | 20 |
| Numbers changed by the rewording | - | 0 |
| Median time of an answer | 3.8 s | 12.4 s |
| Longest | 5.8 s | 27.6 s |

The two answers not reworded hold doses.

## Known problems

- An answer takes about three times as long, and the new wording is close to the checked text.
- 5 of 9 photo answers say "The how often this photo check is right has not been measured".
- Lists of symptoms and measures can lose their line breaks.
- The Judge passed all 20 rewordings. None had a wrong fact, so this does not show that it stops one on a phone.
- With planner v5, one question about a photo and the weather got only the weather; planner v1 had planned both.
- Planner v5 was measured with the pest and soil operations in the list. The app lists only weather and disease.
