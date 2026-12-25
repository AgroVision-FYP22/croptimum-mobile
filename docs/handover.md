# Handover: the full mobile workflow

State on 24 December 2026, branch `feat/mobile-end-to-end`. Read this first, then [AGENTS.md](../AGENTS.md) and the [app README](../apps/mobile/README.md).

**Goal:** a farmer types an English question, with or without a photo, on an Android phone and gets a checked answer. For the paper, we also test whether longer role prompts of about 1,000 tokens, kept in a KV cache, make the small model more accurate.

**In short:** the whole workflow runs on an Android emulator with the real Pest and Disease models. It has not run on a phone. Two adapters are still being trained and a new Planner pack is ready to train.

**Changed after this was written:** the app now uses the weather and disease agents only. Read [ADR 0016](decisions/0016-weather-and-disease-only.md) before the parts below on pest and soil. The disease pack was rebuilt from the cloud's latest version and now gives doses: read [ADR 0017](decisions/0017-doses-on-the-phone.md). The pack in `disease-assets.zip` no longer opens in the app. Planner v5 and a trained Synthesizer and Judge are now the defaults and are downloaded with the model: read [ADR 0018](decisions/0018-trained-adapters-by-default.md). Steps 6 and 7 below changed too: the Synthesizer answers the question above the checked facts ([ADR 0020](decisions/0020-answering-synthesizer.md)). The app can also use the cloud ([ADR 0022](decisions/0022-cloud-tasks.md)). Next steps 1 to 3 are done. Step 4 is not needed while the short Synthesizer prompt is used.

## How one question is answered

| Step | What does it | Uses the language model |
|---|---|---|
| 1. Read place, day, crop, pest name and more from the message | Fixed rules, `apps/mobile/lib/app/turn_inputs/` | No |
| 2. Write the plan | Planner: Qwen3-0.6B with the planner v5 adapter | Yes |
| 3. Check and run the plan | Validator and Workflow Executor | No |
| 4. Find the facts | Weather, Soil, Pest and Disease agents | No |
| 5. Write the checked text | Templates and the evidence gate | No |
| 6. Reword it | Synthesizer. A rewording that loses or adds a fact is dropped, and the checked text is shown | Yes |
| 7. Compare the rewording with the facts | Judge, `PASS` or `ABSTAIN` | Yes |

`apps/mobile/lib/app/assistant_composition.dart` joins the parts. To add an agent, follow [adding an agent](guides/adding-an-agent.md).

## What works and what does not

Tested on 24 December 2026: 2,714 Dart and Flutter tests on a Mac, 19 Kotlin tests, and nine questions on an emulator. The [app README](../apps/mobile/README.md#emulator-check-of-24-december-2026) lists the results.

| Part | State |
|---|---|
| Weather, Soil, Pest by name | Work on the emulator |
| Pest and disease photos | Run with the real models. **No real photo has been tried** |
| Disease by name | Planner v1 never learned the disease operations and often plans a photo check. Without a photo, the app now looks the named disease up instead. Symptoms described without a name still ask for a photo |
| "This is not a leaf" | Not detected. A colour pattern got three possible diseases, with low-confidence warnings |
| Long prompts in the cache | Up to 150 MiB for each prompt. On the emulator, a saved prompt takes 8 to 9% of the time of a full read ([measurements](kv-residency-status.md)) |
| Linked questions, such as fertilizer that depends on rain | Not built. See the open decisions |
| Cloud and hybrid | Not part of the first version |

## Files you need that are not in git

Ask Vihanga for these. Do not commit them or share them outside the team: the rights to some texts and images are not confirmed.

| File | Used for |
|---|---|
| `pest_bundle.zip` | Building with the Pest agent. Unzip it anywhere and pass its folder with `pestBundleDir` |
| `disease-assets.zip` | Disease model and pack. **Ignore its README:** this version reads the files from the phone's storage |
| `soil/` and `soil_map/` packs | Soil agent. They can also be built, see [knowledge_packs](../knowledge_packs/README.md) |
| `planner_plan_pack_v5.zip`, `synthesizer_lora_pack_v2.zip`, `judge_lora_pack_v3.zip` | Training on the GPU server. Each has its own README and CLAUDE.md |
| `planner_eval_v2/`, `planner_eval_v3/` | Test questions. Read the rules below first |

The app downloads the language model and the three adapters (545 MB together) when you tap the button.

## Build and run

Run from the repository root:

```bash
flutter pub get
```

Then from `apps/mobile`, a debug build without the Pest agent:

```bash
flutter build apk --debug --target-platform android-arm64 --android-project-arg=includePestBundle=false
```

Or with it:

```bash
flutter build apk --debug --target-platform android-arm64 --android-project-arg=pestBundleDir=/absolute/path/to/pest_bundle
```

Install with `adb install -r`, which keeps the downloaded model. The app README says where the soil and disease files go on the phone.

Before each merge, run `dart format`, `dart analyze` and every test suite: `dart test` in each package, and `flutter test` in `croptimum_local_ai` and `apps/mobile`. The analyzer shows 12 notes and no errors today.

## Next steps, in order

1. **Collect the Synthesizer and Judge results.** The trained files come back as `synthesizer_lora_results_v2.zip` and `judge_lora_results_v3.zip`.
2. **Train the Planner pack v5.** Start it when the GPU is free. It compares a long prompt, today's short prompt and planner v1 on the same new questions. Its README holds the pass marks, which were fixed before training.
3. **Put the winning adapters in the app.** The trained prompts are already there and switched off. An adapter must be used with the prompt it was trained on, byte for byte. The switches are in the [Local AI README](../packages/croptimum_local_ai/README.md). A Synthesizer adapter also needs approval of [ADR 0015](decisions/0015-synthesizer-adapter.md).
4. **Make room for the long Synthesizer prompt.** The normal context is 2,048 tokens. That prompt and the answer leave about 444 for the facts, so long answers may not fit. Decide on a larger context and measure the memory.
5. **Test real photos** of leaves and insects whose names are known.
6. **Test the Judge** on answers from the trained Synthesizer, labelled by people.
7. **Run on a real 64-bit phone:** time, memory, heat, battery and the timeouts.
8. **Final Planner test** with `planner_eval_v3`, once, after two people have reviewed its labels.

## Open decisions

For Vihanga:

- **Linked questions.** Open-Meteo's best-match forecast has no issue time, so our freshness rule forbids advice based on it. Suggestion: show the forecast and the fertilizer facts together, without advice.
- **Soil and disease packs.** How farmers get them, and the rights to their texts.

For the paper:

- All cache modes use the same 5,120-token context, so two of them pay about 340 MiB they do not need. Is that acceptable for the memory comparison?
- Should the policies count shared prompt cells once? It would save 112 MiB but change when every policy evicts.
- A prompt above 150 MiB runs in full prefill but fails in the cached modes. Is that acceptable?
- Keeping prompts in memory was no faster than loading them from storage on the emulator. Do not claim a benefit before phone results.

## Rules that are easy to break

- **Test questions:** those of `planner_eval_v2` were used once, and no model has seen `planner_eval_v3`. Never tune the app, a prompt or training data on either. Reviewers must not see results.
- **The measured version** is commit `6d1c44b`. Planner v1 stays the paper's baseline.
- **Changing an operation's `plannerLabel`, or the order of the agents, changes the Planner's prompt.** Measure the accuracy again after that. Installing the disease pack changes it too.
- **Do not reword the answer templates** without training again: the Synthesizer and Judge packs were trained on that text.
- **Do not edit the prompt files copied from the packs:** `long_plan_prompt.dart` and `finalizer_prompts.dart`.
- **Do not change the paper's methods** without asking Vihanga.
- **Keep out of git:** models, data packs, source texts, test questions, the paper draft and secrets.
- The list of restricted pesticides is a copy from the cloud repository. Keep the two the same.
