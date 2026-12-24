# ADR 0019: Choose the phone or the cloud once per question

Status: Proposed. It changes the paper's method, so it needs the team's agreement.

## Context

The [methodology](../research/edge-cloud-methodology.md) places every task separately, using energy budgets and a lookahead search. That is not built. The phone answers simple questions fully, but not comparisons, several days, decisions or follow-ups.

## Decision

`TurnRouter` picks one side for the whole question, before planning, without a model.

1. **Safety checks.** The Mode Resolver's own checks for battery, heat, memory, network and sharing. If one side is blocked, the other is used.
2. **Hard signs.** Fixed patterns look for several days, places or diseases, symptoms without a photo, a decision, a calculation, or a reference to an earlier message.
3. **Points.** The side with fewer points answers. A tie stays on the phone.

`seconds / 15 + 2 * (1 - quality) + 0.6 * cloudTokens / 21600`

The time and quality terms follow methodology A3. The token term is new. Task placement, energy budgets and the learned baseline remain future work.

## Values

All values are in `turn_router.v1.json` and are trial values. The cloud quality values (0.95 easy, 0.85 hard) are **assumptions, not measurements**; our rated runs gave 0.80 (easy) and 0.72 (hard). Results must use rated answers, never these values.

## State on 24 December 2026

- **Not compiled or tested yet:** the Dart code. No Dart SDK was available. The Python copy has been run.
- **Not connected:** the app does not call the router, and there is no cloud bridge.
- **Replay of the 16 trial questions (all hard):** 14 were recognised on the first run. Missed: C2 (collar rot was not in the list) and Q2 ("Is that okay?"). Both were then fixed, so the later 16 of 16 is not evidence.
- **Token weight: 0.6**, chosen on 25 December 2026 from the 30 pilot questions. At 0.4, simple weather questions went to the cloud, because it took 5.1 s. From about 0.56 to 1.15 keeps them on the phone and still sends hard questions to the cloud. Report other weights as well.
- **Phone time for hard questions: 11.6 s**, its pilot median when it gave an answer. The median of all hard messages is 3.8 s, but only because the phone often gave up early, and using it rewarded not answering. With 11.6 s, hard questions still go to the cloud at the measured cloud quality of 0.72.
- **Replay of the 30 pilot questions at 0.6:** 12 of 15 easy questions stay on the phone, and all 15 hard ones go to the cloud (their two simple first messages stay). The three easy questions that join a disease and the weather go to the cloud, because the phone needs 19 to 29 s. The rules were written after seeing these questions, so this is not evidence.
- The patterns are English only.
