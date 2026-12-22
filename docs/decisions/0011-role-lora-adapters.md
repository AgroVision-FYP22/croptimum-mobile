# ADR 0011: one optional LoRA adapter per role

Status: implemented, off by default. The native code has not been built for Android yet; see [Evidence](#evidence). Date: 22 December 2026.

## Context

The Planner, Synthesizer and Judge share one local model. A LoRA adapter has been trained for the Planner and another for the Judge; the Synthesizer uses none. The runtime therefore has to change adapters between calls without reloading the model. This is the native work that [ADR 0009](0009-topic-planner.md) lists as not implemented.

Two properties of llama.cpp (pinned commit `09c1410`) shape the design:

- Adapters are set on the context and stay set until replaced.
- A saved sequence state does not record which adapter produced it, and llama.cpp restores it under any other without complaint. The same tokens give a different state under another adapter.

## Decision

1. **Configuration.** An adapter is named by the SHA-256 of its file and a scale (`RoleAdapter`). Only the Planner and the Judge can have one.
2. **Loading.** Adapters are loaded right after the base model and kept with it. They are freed after the context and before the model.
3. **Selection.** Before anything is decoded for a role, checkpoint creation and resident prefill included, the native side replaces the whole adapter set with that role's adapter, or with none. Selection happens at the start of a call, not as cleanup at the end, so a cancelled, failed or timed-out call cannot leave an adapter behind for the next one. Each request also names the adapter it expects, and a mismatch fails.
4. **Cache identity.** The adapter's hash and scale, or `none`, are part of the identity of every disk checkpoint and resident sequence, per role. A mismatch leads to a full prefill. The identity version is now `v2`, so checkpoints made before this change are rebuilt once. The residency verification marker covers the adapters of all roles.
5. **Failure.** A missing, damaged or incompatible adapter fails the calls of its role with a message that says why. That role never runs without its adapter; the other roles are not affected.
6. **Readiness.** At start-up `usableRoleAdapters` checks each configured file: its hash, that it is a LoRA adapter, and that its architecture is the installed model's. A role is in the result only if its adapter is ready. The Planner's adapter and its trained prompt are used together or not at all: if the adapter is not ready, the app uses the ordinary topic prompt without an adapter. A Judge adapter that is not ready is reported in the log and the Judge runs without one, as it does today.
7. **Memory.** The KV controller subtracts the adapters' size from the free-memory estimate only while its memory reading predates the model load. Later readings already include them.

## Supplying adapters

Files sit beside the model in the app's private no-backup folder and are never bundled:

| Role | File | Build setting |
|---|---|---|
| Planner | `planner-adapter.gguf` | `CROPTIMUM_PLANNER_ADAPTER_SHA256`, with the switch of its prompt: `CROPTIMUM_TRAINED_PLANNER=true`, or `CROPTIMUM_WHOLE_PLAN_PLANNER=true` for the adapter of [ADR 0012](0012-whole-plan-planner.md) |
| Judge | `judge-adapter.gguf` | `CROPTIMUM_JUDGE_ADAPTER_SHA256` |

The [package README](../../packages/croptimum_local_ai/README.md#role-adapters) has the commands.

## Consequences

- **The trained Planner adapter cannot be used with the model the app installs today.** It was trained for Qwen3-0.6B. The app downloads, and the native code accepts, only LFM2-700M. With LFM2 the adapter is reported as incompatible and the ordinary prompt is used. Changing the base model is a separate decision.
- The start-up check compares architectures, not tensor shapes. An adapter for another size of the same architecture passes it and is refused at model load. The Planner's calls then fail and the Assistant uses its keyword plan.
- Readiness is decided when the Assistant is created. After installing the model or an adapter, restart the app.
- Changing adapters makes llama.cpp plan its compute graph again before the next decode. On a busy Mac this took 5 ms at the median and 36 ms at most. It has not been measured on a phone.
- There is no in-app download for adapters.

## Evidence

**The Android native build has not been done.** The pinned llama.cpp source and the Android Gradle plugin were not on the development machine and were not downloaded.

Checked on a Mac:

- The adapter functions' signatures and behaviour were read from the source at the pinned commit.
- `slm.cpp` passes a syntax check with the Android NDK compiler, and `SlmChannel.kt` and `RoleAdapters.kt` compile against the Android and Flutter jars. The native check used the headers of Homebrew's llama.cpp 1.2.0, which is another version than the pinned one.
- The same `slm.cpp`, linked to that Homebrew library and called through JNI, ran the real Planner adapter on Qwen3-0.6B Q4_K_M:
  - With the adapter, all 84 kit questions got the reply recorded when the adapter was evaluated.
  - On 16 of them, the bare model right after an adapter call gave the same reply as an engine that never loaded the adapter; the adapter's own reply differed on 15.
  - Restored checkpoints gave the same reply as a full prefill, with and without the adapter. llama.cpp also restored a state made under the other setting, which is why the identity check is needed.
  - Cancellation, unloading, reloading and damaged or wrong files behaved as described above.
- Without the adapter, only 39 of 84 replies equal the recorded ones. The cause was not established. The runs differ at least in the llama.cpp version, and possibly in the model file. Adapter leakage is ruled out for the 16 questions compared.
- Dart tests cover selection, identity, readiness and failures with fakes. The Kotlin tests of `RoleAdapters` passed with a minimal stand-in for JUnit, not through Gradle.

Not checked: any emulator or phone, speed and memory on a device, checkpoints written by the Android channel, resident sequences with adapters, and a real Judge adapter.
