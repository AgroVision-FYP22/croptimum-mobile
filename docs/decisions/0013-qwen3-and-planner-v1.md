# ADR 0013: Qwen3-0.6B as the local model, with planner v1

Status: implemented. [ADR 0018](0018-trained-adapters-by-default.md) replaces planner v1 with planner v5 as the default. A debug build without the Pest Agent compiles for `arm64-v8a` and `x86_64`, and it was run with the model and planner v1 on an arm64 Android 14 emulator; see [Emulator check](#emulator-check). It has not run on a phone. Date: 23 December 2026.

## Context

The app installed LFM2-700M, but the role adapters of [ADR 0011](0011-role-lora-adapters.md) are trained for Qwen3-0.6B, so no build could use them. The Planner's adapter also had to be copied to each phone by hand. Its final training round is done.

## Decision

1. **The shared model is Qwen3-0.6B Q4_K_M**, the file the adapters were trained and scored for. It replaces LFM2-700M for all roles.
2. **Planner v1 is downloaded with it.** `apps/mobile/lib/app/local_models.dart` pins both files: a URL at one commit, the size and the SHA-256. One button installs both, 504 MB together, and only after the user taps it.
3. **Adapters live in a public Hugging Face repository**, [croptimum/mobile-planner-lora](https://huggingface.co/croptimum/mobile-planner-lora). A private one would need a token inside the app. No model file is in git.
4. **Whole plans are the default** ([ADR 0012](0012-whole-plan-planner.md)), because that is the format of planner v1. `CROPTIMUM_WHOLE_PLAN_PLANNER=false` turns them off. `CROPTIMUM_PLANNER_ADAPTER_SHA256` still selects an adapter supplied by hand; it is then neither downloaded nor replaced.

To release a new adapter, upload it and change the values of `plannerAdapter` together. The app compares the installed adapter's content, because two versions have the same size, and offers the download again.

## Why planner v1

It is the v4 training round. Whole plans right, on the 4-bit model with the grammar:

| Test | v3 | v4 = planner v1 |
|---|---|---|
| Planner evaluation, development half, the app's operations | 68 of 79 | 76 of 79 |
| The same, a made-up operation list | 69 of 84 | 71 of 84 |
| Kit questions through the app's code (right agents) | 71 of 84 | 74 of 84 |
| Generated questions on general subjects | 538 of 600 | 509 of 600 |
| Results passed to another operation, planner evaluation | 15 of 17 | 11 of 17 |

The table was run on a Mac with another 4-bit build of the same model. Repeated there with the exact file the phone installs, planner v1 gave the same scores: 76 of 79, 71 of 84 and 74 of 84 (keyword rules reach 64 of 84 on the kit questions). Without the adapter, the same prompt and grammar gave 5 of 79 and 3 of 84; that prompt was made for the adapter, so this shows what the adapter adds and not how well the bare model could plan with another prompt. The labels are not reviewed. The training examples of v4 were written after reading v3's mistakes on these development questions, so the numbers show progress and are not a final evaluation.

The 256 test questions were run once on 23 December 2026, after the app was fixed and before people reviewed the labels, so this result is preliminary. On the 242 the app can represent, the whole plan was right for 226 (93.4%) with labelled inputs and 211 (87.2%) in the complete app; keyword rules reached 99 and the bare model 23. On a made-up operation list, 37 of the 60 questions that need one task's result in another were linked correctly. Do not tune the app on these questions; an improvement needs new ones.

## Emulator check

On 23 December 2026 the app downloaded both files with its own button, accepted planner v1 after a restart, and answered three English questions (a forecast, a soil test, and soil plus weather with "there") with the right operations. The soil packs were copied in by hand.

Seconds on an emulator with 4 cores and 4 GB, one run each, on a Mac that was also busy. These are not phone figures.

| Turn | Default build: plan | Default build: whole turn | Dot-product build: plan | Dot-product build: whole turn |
|---|---|---|---|---|
| Forecast, first turn after installing (no saved prompt) | 15.0 | 23.5 | 9.7 | 14.2 |
| Soil test (saves the prompt) | 14.5 | 35.0 | 8.5 | 23.1 |
| Soil and forecast (saved prompt reused) | 4.1 | 37.2 | 2.3 | 22.5 |
| Forecast after a normal restart (saved prompt reused) | not run | not run | 5.2 | 9.1 |

- The app used about 1.1 to 1.3 GB of memory (PSS).
- In the soil turns most of the time is the Synthesizer call, not the plan. The text shown was the checked text.
- With one core, the emulator's own setting, planning passed its 60 s limit and the keyword plan was used.
- The "dot-product build" was a trial. It is replaced by the choice described below.

## CPU code chosen on the phone

The first arm64 build used only instructions that every arm64 phone has, which is slow. Requiring newer ones would crash older phones. The arm64 build now contains ggml's CPU code four times (`armv8.0_1`, `armv8.2_1`, `armv8.2_2`, `armv8.6_1`; about 3.5 MB together), and `load_cpu_backend` in `slm.cpp` loads the best one the processor supports. ggml makes the check before running any other code from a library. The log line `CroptimumSlm: CPU code: ...` names the choice. The model, adapter, prompt and decoding are unchanged.

Checked on the emulator: it chose `armv8.2_2`; `armv8.6_1` and the three SVE and SME levels were refused, and the three lower levels loaded. The three questions above gave the same operations. Installed in turn three times each, the whole first forecast took 42.3, 15.5 and 12.2 s with the old build and 37.1, 8.4 and 9.1 s with the new one. The Mac was short of memory, so only the direction is meaningful.

- The SVE and SME levels are built by ggml but left out of the app, because they have not been tested.
- The libraries now share one C++ runtime (`c++_shared`). A build with the Pest bundle has not been tried with it.
- An x86-64 build, for emulators, keeps one static library.

## Consequences

- **Planner v1 more often stops after the first of two connected operations.** No operation in the app uses another's result today. When one is added, compare v3 and v4 again.
- The Assistant decides at start-up which adapters are ready, so the app must be restarted after the download. Until then the ordinary topic prompt runs on the bare model, or the keyword plan if the model is missing.
- The Synthesizer and the Judge now run on bare Qwen3-0.6B. In a live run of twelve questions on a Mac, the Synthesizer's wording was kept for one of nine answers; the others fell back to the checked text.
- Emulator measurements recorded before this change used LFM2-700M and do not describe the current model.
- A phone that installed LFM2-700M keeps that unused file (469 MB) until the app's data is cleared.
