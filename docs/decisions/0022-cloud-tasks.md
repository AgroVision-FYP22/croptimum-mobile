# ADR 0022: Run tasks in the cloud first, and fall back to the phone

Status: **Accepted for the prototype; choosing the cloud first is an app rule, not the paper's placement policy.** Date: 25 December 2026.

## Context

The bridge can run one task through `POST /edge/tasks`, and the app has sign-in. The [placement policy](../../packages/croptimum_orchestration/lib/src/placement/task_placement_policy.dart) ranks implementations by estimated cost. There are no measured cloud costs, so its ranking would not say anything about the cloud yet. It is part of the research method and is not changed here.

## Decision

1. **Off by default.** Three switches: use the cloud, share approximate location, share picked photos. Kept in `execution_settings.json`; missing or damaged means all off. Signing out turns them off.
2. **Mode.** Hybrid when the switch is on, the farmer is signed in with consent and the phone is online; otherwise mobile. The turn is always the phone's; cloud mode is never chosen.
3. **Implementations.** In a hybrid turn each of `weather.forecast`, `disease.identify` and `disease.lookup` gets a second implementation, `<operation>.cloud`, version `edge-1`. Operations, and so the Planner's prompt, do not change.
4. **Choosing.** `CloudFirstPlacementPolicy` takes the cloud when the policy's own checks (permissions, network, readiness, locale, budget) allow it, else chooses among the phone's. Data the farmer does not share is a reason for that one task to stay on the phone, not the whole turn.
5. **Fallback.** Any cloud failure except cancellation marks the cloud unready for the rest of the turn and is returned as retryable, with its code. A server's `retry-after` is dropped. A hybrid turn allows three tries of a task: one in the cloud, two on the phone.
6. **Time.** A cloud attempt takes at most 25 seconds.
7. **Independent cloud tasks run side by side,** because the project measures turn latency. Once a cloud failure is known, no new cloud attempt starts in that turn. Attempts already running may finish, and a good result from one is kept.
8. **The photo privacy class** in the policy is now `photo`, the name the operations use. It was `image`, so no photo task could run in the cloud.

## Assumed, not measured

- Nothing measures the server before a turn. The mode resolver needs a round-trip time and a failure rate, so the app gives it 500 ms (unless the device monitor has a reading, which nothing supplies today) and no failures. The first cloud task is the real test.
- The cloud cost estimates are guesses.

## Consequences

- A server that hangs costs one question up to 25 seconds, once. The next question tries it again.
- A failing cloud can be called by each task that was already on its way, not only by the first.
- A result carries the site and implementation that produced it, so evaluation can separate them.
- Choosing by this rule must not be reported as a result of the placement method.
- Cloud-written answers are [ADR 0023](0023-cloud-written-answers.md).
- **Not built:** measured cloud costs, a health check, and remote cancel (closing the connection only stops the phone waiting).
