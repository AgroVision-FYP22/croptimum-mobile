# ADR 0027: Place each step by cost, and keep the Synthesizer and the Judge together

Status: **Accepted by Vihanga for a development build behind a switch. It is not tuned, and the team has not agreed it yet.** Date: 26 December 2026.

## Context

A hybrid turn takes the cloud whenever it can ([ADR 0022](0022-cloud-tasks.md), [ADR 0023](0023-cloud-written-answers.md)). It never compares the two sites. Randeepa's handover of 26 December describes a policy that does, `c-hard-1`, tuned and tested in a simulator. This record adopts that policy as the base and changes one rule. The cloud Planner is [ADR 0025](0025-cloud-planner.md) and the restart is [ADR 0026](0026-cloud-restart.md); both are drafts from the same handover.

## Decision

1. **Hard limits first.** Permission, consent, the cloud switch, the link and the time left remove a site before any score. So do the phone model's limits: at least 935 MB free, battery above 10% or charging, no severe heat. No score brings a removed site back.
2. **Then the lowest cost wins:**

   `seconds + 0.35 x cloudTokens / 1000 + 100 x planOrWorkerLoss + 110 x answerLoss + 0.5 x secondsOver30`

   Weights and tables come from one versioned file. The code is plain Dart and calls no model.
3. **Before planning,** the policy chooses one of: the whole question in the cloud, hybrid with a cloud Planner, hybrid with a phone Planner, or all on the phone.
4. **Workers** of one wave are placed together. A phone worker that reports it could not do the job runs once more in the cloud. If that fails too, the phone's result stays.
5. **The Synthesizer and the Judge are one step at one site.** The choices are both in the cloud, both on the phone, or the checked facts alone. A draft written at one site is never judged at the other. This is the change to `c-hard-1`, which places them apart.
6. **One rewrite** after a rejection, at the same site as the Judge that rejected it. In the cloud it is the redraft that `POST /edge/finalizations` already does. On the phone it is new. After a second rejection the farmer sees the checked facts.
7. **A lost link** during a cloud call: the policy compares waiting and sending again with using the phone. If the answer step was lost, the phone does both parts or none.
8. **The record** of a turn holds the policy version, every score, why a site was removed, and the site, time and tokens of each step that ran. It never holds the farmer's words. An unknown value is recorded as unknown.

## Why together

- The cloud Judge caught 57 of 60 planted mistakes and the phone Judge 29 of 60.
- The phone refused all five cloud drafts, in both runs of [ADR 0024](0024-choose-synthesizer-and-judge-site.md).
- The normal cloud endpoint already does both, so no unjudged text leaves the server and `EDGE_SPLIT_FINALIZATION_ENABLED` stays off. The selectors of ADR 0024 remain a development tool.

## What this does to the simulated results

`c-hard-1` lost 1.9 points of quality against all-cloud, was 31% faster and used 40% fewer cloud tokens. **Those numbers do not describe this record.** It ended 34% of finished phone-owned turns with a cloud Synthesizer and a phone Judge, and those turns now need another choice. If all of them used the cloud Judge, the token saving would fall to about 35% (a hand estimate from the policy's tables). The simulator must run again, with new tuning, before any number is reported.

## Tested later, one at a time

Each is kept only if the simulator, and then the phone, shows that it helps.

- **Coverage check:** code compares the days, places, crops and diseases in the question with the phone's plan.
- **A cloud plan instead of the restart** of ADR 0026, when the phone's plan fails.
- **A difficulty model that also reads the workers' findings.** The present one reads only the question and was no better than the fixed rules on 150 new questions (70% against 71%).

## What is built

`--dart-define=CROPTIMUM_PLACEMENT=cost` turns it on in the app. A release build, a build with no backend and a turn with the cloud switch off behave as before.

- The choice before planning, the cloud plan (`POST /edge/plans`, the phone's side only), placing the workers, one more cloud run of a phone task, waiting for a lost link, and one site for the Synthesizer and the Judge.
- A record of each hybrid turn on the answer (`AssistantAnswer.placement`), also printed with the timing trace. It is not stored.
- A link history of counts, kept in a small file.

## What is not built

- **The whole question in the cloud,** and the restart of ADR 0026. The app has no cloud-owned turn, so that choice is always refused.
- **The phone rewrite** of point 6. The phone model is greedy and its prompt may not change, so a second draft would be the same text. In the cloud the server redrafts as before.
- **The full cloud agents.** Tasks still use today's operations, so a second cloud run does not yet cover a forecast for several days or places.
- **A measured link speed.** Where the phone has none, the formula assumes 0.12 s and 1.4 Mbit/s and the record says unknown.
- **Cloud tokens.** The server does not report them; the record holds none.
- **The emergency flag** of a cloud plan is only recorded. The app has no approved safety text for it.

Nothing has been measured on a phone or against a real server, so no benefit is claimed.

## Consequences

- Replaces the proposed [ADR 0019](0019-turn-router.md), and the cloud-first rule of ADR 0022, once the team accepts it. Until then the app behaves as before unless it is built with the switch.
- `AGENTS.md` changes as ADR 0025 and 0026 propose, when they are accepted.
- The 246 policy test cases include split pairs and must be made again.
- The formula is not the one in the paper's draft, which has neither quality nor tokens. The team must decide which one the paper describes.
- The tables rest on 200 questions rated by a model, not by a person. They describe the **full** cloud agents, not the fixed tools behind today's `POST /edge/tasks`.
- Message formats: [placement messages](../contracts/placement-messages.md).
