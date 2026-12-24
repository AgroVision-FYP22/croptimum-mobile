# ADR 0015: a LoRA adapter for the Synthesizer

Status: **Proposed**, for the project owner to approve. Since [ADR 0018](0018-trained-adapters-by-default.md) the app already uses a trained Synthesizer adapter by default, ahead of that approval. It has the short prompt, so the context limit described below for the long one does not apply. Date: 24 December 2026.

## Context

[ADR 0011](0011-role-lora-adapters.md) allows an adapter for the Planner and the Judge only, because the Synthesizer had none. The bare model's rewording is refused in almost every turn, and the farmer reads the checked text instead ([ADR 0007](0007-slm-finalization.md)). An adapter for the Synthesizer is now being trained, with a fixed prompt of 1,092 tokens.

## Proposal

1. The Synthesizer may have an adapter, under the same rules as the other two roles in ADR 0011: named by its SHA-256 and scale, checked at start-up, applied before anything is decoded for the role, and part of the identity of every cached state.
2. The file is `synthesizer-adapter.gguf` beside the model. `CROPTIMUM_SYNTHESIZER_ADAPTER_SHA256` names it at build time. Without that setting the Synthesizer runs on the bare model, as today.
3. The adapter and the prompt it was trained on are used together or not at all, as for the Planner. If the adapter is not ready, the app keeps the present prompt.
4. The checks after the Synthesizer stay as they are: wording that loses or adds a fact is refused, and the Judge still decides. The adapter does not make its output trusted.

## What approval would still need

- The trained adapter, and a comparison with the present result on questions that were not used for training.
- The trained prompt in `croptimum_agents`, chosen by whether the adapter is ready. This change does not touch that package.
- A pinned download in `local_models.dart`, about 20 MB, if every user should get it.
- A decision about the 2,048-token context of the normal build. The 1,092-token prompt and 512 tokens of output leave 444 for the checked findings and the chat markers. ADR 0007 puts the longest checked answers at about 400 tokens. If the limit is exceeded the call fails and the turn ends with "could not be verified", although the checked text was available.

## Consequences

- Each loaded adapter takes about 20 MB for as long as the model is loaded, whichever role runs.
- A turn has one more change of adapter. The measured cost is in [kv-residency-status.md](../kv-residency-status.md#adapter-swaps).
- For the paper, the Synthesizer would then no longer be the bare model. The five cache policies are not affected, but the description of the roles is, and results from before and after must not be mixed.

## Evidence

The runtime part ran on the emulator with a Planner adapter standing in for a Synthesizer one. That tests loading, selection and cache identity only and says nothing about answers.
