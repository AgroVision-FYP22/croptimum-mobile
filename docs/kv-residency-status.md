# Role KV cache: status and measurements

Updated 24 December 2026. Everything measured here ran on an emulator. Nothing has run on a phone.

## What exists

- The policies, the ledger and the event log are in `packages/croptimum_local_ai/lib/src/kv_cache/`; the native side is `slm.cpp`, `SlmChannel.kt`, `KvLimits.kt` and `RoleAdapters.kt`.
- **Normal builds** run one role at a time in a 2,048-token context and keep each role's fixed prompt in a checkpoint on disk.
- **Research modes** (debug builds with `CROPTIMUM_KV_MODE`) load a 5,120-token context with four sequences: one working and one per role. All five modes use this same context.
- Residency is used only after `lib/kv_residency_validation.dart` has passed for the exact model, runtime, context, adapters and app installation. Installing the app again needs a new validation.

## Limit per prompt

The saved state of one role's fixed prompt may be at most 150 MiB (157,286,400 bytes). The limit is per prompt, not for all roles together. The runtime measures the state with `llama_state_seq_get_size` after decoding the prompt and before storing or retaining it.

A larger prompt fails the call, with the role, the tokens and both sizes in the message. The prompts are fixed at build time and the size is the same on every phone, so this is found in development. Full prefill stores no state and is not limited: a prompt over the limit still runs in `fullPrefill` and fails in the other modes.

The state takes about 114,700 bytes per token, so the limit is about 1,371 tokens.

| Fixed prompt | State file | Result |
|---|---|---|
| 888 tokens | 101,857,860 bytes (97 MiB) | cached |
| 1,007 tokens | 115,507,636 bytes (110 MiB) | cached |
| 1,103 tokens | 126,519,220 bytes (121 MiB) | cached |
| 1,362 tokens | 156,227,556 bytes (149 MiB) | cached |
| 1,412 tokens | 161,957,104 bytes (154 MiB), measured, not written | refused |

The normal build keeps one such file per role, so three prompts of these lengths need about 330 MiB of storage.

## Context size

From the pinned llama.cpp source (`09c1410`), confirmed on the emulator:

- **The working sequence shares the prefix.** In a unified cache `seq_cp` only marks the resident cells as also belonging to the working sequence; no data is copied. Three prefixes of 4,043 tokens together were reused in a 5,120-token context, where a second copy of one would have needed 5,414. A full prefill of the same prompt beside them failed, as it should, and left the three intact.
- **The whole cache is paid for at load.** llama.cpp allocates and clears it when it creates the context, so memory follows the context size, not the number of tokens in use. Releasing a role does not give memory back.

The policies' ledger charges the working sequence in full, prefix included. With prompts of about 1,000, 1,092 and 878 tokens, 400 tokens of input and 512 of output, that is just under 5,000, so the context is 5,120 (560 MiB). Charging shared cells once would allow about 4,096 (448 MiB), but it changes when all policies evict, so it was not done; see [open questions](#open-questions-for-the-paper).

Three prompts all near the limit fit in memory, but the ledger would then evict one of them before a long call.

**The normal build's 2,048 tokens become tight.** With the 1,092-token Synthesizer prompt and 512 tokens of output, about 444 are left for the findings and the chat markers. The longest checked answers need about 400 ([ADR 0007](decisions/0007-slm-finalization.md)). The size will be decided when the trained adapter arrives; every extra 256 tokens cost 28 MiB on every phone.

**Low memory.** Before loading the large context, the runtime checks that the free memory, less Android's low-memory threshold, covers the cache plus 1 GiB. If not, or if the allocation fails, it loads the normal context. The reason, `low_memory_for_resident_context` or `resident_context_allocation_failed`, appears in the capabilities and in the policy events. It never loads a smaller resident context, because that would change the experiment. Both cases were forced and checked on the emulator.

## Measurements

**Configuration.** Pixel 3a API 34 arm64 emulator, 4 cores, 4 GB, on an Apple M4 Mac; debug build without the Pest bundle; Qwen3-0.6B Q4_K_M, no adapter; llama.cpp `09c1410`, CPU code `armv8.2_2`, 2 threads, batch 128, greedy. Prompts are neutral filler of 1,007, 1,103 and 888 fixed tokens plus 26 variable ones, and the outputs were 17 tokens. Each process measured one configuration, two repeats per role; the configurations were rotated. Tool: `lib/kv_long_prompt_probe.dart`.

### Time

**The result is the ratio between paths, not the seconds.** Each call is compared with the full prefill of the same prompt in the same process, moments earlier. Time is up to the first output token.

| Configuration | Path | All calls: % of full prefill, median (middle half) | Without calls touched by Mac sleep |
|---|---|---|---|
| 2,048, one sequence (normal build) | first use, writes the checkpoint | 101 (72–105), n=24 | 103 (78–105), n=15 |
| | restore from disk | 8 (7–9), n=24 | 8 (5–9), n=15 |
| 5,120, four sequences (research) | first use, writes the checkpoint | 107 (98–120), n=18 | 111 (98–120), n=14 |
| | restore from disk | 9 (8–11), n=18 | 9 (8–11), n=14 |
| | resident in memory | 9 (7–12), n=18 | 8 (3–12), n=6 |

- A cached prompt removed about nine tenths of the wait before the first token.
- **Resident was barely faster than disk.** Reading and checking the file took a median of 0.28 s (0.13–0.49); the rest is the prefill of the variable part, which both paths need. The file was probably still in the system's file cache, so a phone may show a larger gap.
- Outputs were identical across all paths in every completed run.

Seconds, only as a range, for an **emulator on a Mac on battery, not phone figures**: full prefill 7.5–37.0, restore 0.6–4.6, resident 0.5–3.1.

The seconds fell into a fast and a slow group. The cause was not proved. Low Power Mode is possible: it was on when checked at 14:28, but its state during the earlier runs was not recorded. The emulator's low priority alone does not explain it, because calls were still slow after a restart at normal priority. Sleep was excluded by dropping every pair with a call inside a period when the power log shows the Mac asleep or half awake.

Runs of 24 December 2026, all on battery according to the power log:

| Finished | Run | Emulator priority | Notes |
|---|---|---|---|
| 10:45 | swap, Planner and Judge | low | other test runs on the Mac at the same time |
| about 10:54 | swap, Planner and Synthesizer | low | |
| 10:57, 11:34, 13:18 | 2,048, one sequence | low | the Mac slept during the second and third |
| 11:02, 11:15 | 2,048, four sequences | low | each ended in the failure described under Memory |
| 11:07, 11:26, 11:43 | 5,120, four sequences | low | the Mac slept during the second and third |
| 14:43 | swap, Planner and Judge | normal | Low Power Mode on at 14:28 |
| 14:49 | 2,048, one sequence | normal | Low Power Mode on at 14:28 |

Left out: a 5,120 run at normal priority, spoiled because the Mac slept from 14:55, so that configuration has no complete run at normal priority; two runs stopped by hand after 14:30 to shorten the plan; one stopped at 14:28 before the restart; and a first trial at 10:29 while the Mac was heavily loaded.

### Memory

Memory of the whole app (PSS, sampled about every 250 ms, so short peaks may be missed):

| Configuration | Processes | Before load | Highest, one role at a time | Highest, three resident |
|---|---|---|---|---|
| 2,048, one sequence | 4 | 201 MiB | 1,197 (1,195–1,201) | not possible |
| 2,048, four sequences (research modes before this change) | 2 | 203 MiB | 1,202 (1,202–1,203) | could not hold all three |
| 5,120, four sequences | 3 | 201 MiB | 1,538 (1,534–1,539) | 1,535 (1,533–1,536) |

- The larger context costs about 340 MiB, as calculated (336). Four sequences by themselves cost almost nothing.
- After all three roles were released the app still used 1,531 MiB.
- In the old research context the second prompt was refused, and a later call failed for lack of room.

## Adapter swaps

Two existing adapter files stood in for two roles, to test the mechanics only; this says nothing about answer quality. The Planner had its own adapter, and the Judge or the Synthesizer had the other file. The third role ran on the bare model.

Checked on the emulator, 36 of 36 checks in each of three runs (Planner with Judge twice, Planner with Synthesizer once):

- The bare model and the two adapters give different outputs, so the right one is active.
- After switching away and back, a role gives the same output as after a fresh load: from a checkpoint, from a resident prefix and with a full prefill.
- A state made under another adapter is not offered, and is refused as `incompatible` if asked for.
- A configured adapter whose file is missing fails the call. The bare model is not used instead.

Swap time: 60 pairs per run, each comparing a call after a call with another adapter to one after the same adapter. Both include a prefill of about 30 tokens.

| Run | Extra time after a swap, median (middle half) |
|---|---|
| Planner and Judge, 14:43 | 2 ms (−37 to 39) |
| Planner and Synthesizer, 10:54 | 22 ms (−43 to 128) |
| Planner and Judge, 10:45, busy Mac | 19 ms (−45 to 45) |

The swap cost is smaller than the variation between calls, which took about 0.5 to 1.1 s. Both adapters stay loaded and take 39 MiB together.

## Not done

- The residency validation (`lib/kv_residency_validation.dart`) has not been run on this final code, so the policies would not use residency yet. The results above come from the probe, which calls the runtime directly.
- No run on a phone: speed, memory, a cold file cache, low-memory kills, heat and battery are open.
- No trained Synthesizer or Judge adapter, and none of the real long prompts.
- No whole Assistant turn with long prompts, and no comparison of the five policies.

## Open questions for the paper

1. **Same context for all modes.** Full prefill and on-demand now also pay about 340 MiB they do not need. That keeps the comparison to one variable, but the memory of those two is then not what a phone would need. The normal build's figures above show the difference.
2. **Ledger.** Should shared cells be charged once? It would save 112 MiB of context, but all policies would evict differently.
3. **Residency gives little over disk here**, and evicting a role frees no memory. Whether adaptive residency pays off has to be shown on a phone.
