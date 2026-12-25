# ADR 0026: Restart a question in the cloud when the phone cannot plan it

Status: **Draft, not agreed. Nothing here is built.** Date: 26 December 2026.

## Context

Sometimes the phone planner visibly fails: it gives no plan, or a plan that does not pass the check. The app then uses its keyword plan or asks the farmer (`_plan` in `assistant_turn.dart`).

The placement policy instead gives the whole question to the cloud. In the simulator this happens for 1.1% of questions. Without it, in the worst case, the loss on hard questions grows from about 5.6 to 7.8 points, over our limit of 6.

`AGENTS.md` section 2 says that a phone-owned turn stays with the phone (rule 1), and that ownership is never moved silently in the middle of a turn (rule 2). So the policy's step cannot be a hidden move.

## Decision

1. **It is a new turn, not a move.** The phone ends its own turn first, with its own final state. Then the app starts a new turn that the cloud owns from the start. Rules 1 and 2 keep their wording.
2. **When.** Only if the phone planner failed visibly **and** no task has started. Later failures never restart; they use task retries or an honest stop. "Failed visibly" means no usable reply, a time limit, or a plan that fails the check. It does not mean a missing input or a clear decline.
3. **At most one restart per question.** A cloud turn never restarts on the phone or in the cloud.
4. **When it is not allowed.** The farmer chose phone only, is signed out, has not consented, has the cloud switched off, or is offline. The app then uses the keyword plan or asks the farmer, as today.
5. **The farmer sees it.** The app shows a line such as "The phone could not plan this question. The cloud is answering it." The answer is marked as written by the cloud. Suggested: no extra tap, because the cloud switch already gives consent and its text will say this.
6. **What is sent.** The question, plus the photo and location only if their own switches are on. Nothing from the stopped phone turn is sent: no plan, results or notes.
7. **The link between the turns.** The new turn has its own id and stores the old turn's id and a reason code. The farmer's history shows one question and one answer. The record keeps both turns.
8. **Time and tokens count from the first turn.** Any measurement starts when the farmer sent the question, and includes the failed phone planning.

## Change to `AGENTS.md`, section 2, rule 2

Add this sentence at the end:

> A phone turn that could not make a valid plan may be ended and followed by one new, linked cloud turn, if the farmer allows the cloud and the app shows it (ADR 0026).

## Other choices

- **No restart.** Simplest, and no rule changes. The phone uses its keyword plan. The simulator treats this case as no answer, so the real loss may be smaller. **If the keyword plan proves good enough, drop this ADR.**
- **Ask the cloud only for a plan** ([ADR 0025](0025-cloud-planner.md)). The phone keeps the turn, so this needs no restart. The tuned policy was not tested this way. It is worth a simulator test before the restart is built for farmers.
- **Move the turn silently.** Not allowed by rule 2, and unfair to the farmer.

## Consequences

- The app needs a turn that the cloud owns. It has none today, and the phone's workflow store accepts only phone-owned turns. This is the largest part of the work.
- The cloud chat has no request id from the phone, so a resend can ask twice. It needs one before farmers use this.
- **In the development build** the test endpoint `/chat/eval` can stand in for the cloud turn. It does not send the farm field, so location questions need care.
- A restarted question costs the time of both turns.

## Not known yet

- The 1.1% and the point losses are **simulated**.
- How often the real phone planner fails visibly, and how good the keyword plan is then.
- Whether farmers understand the message. It also needs Sinhala and Tamil text.

## Tests needed

- The phone turn is closed before the cloud turn starts.
- There is no restart after a task has started, and never a second one.
- Phone only, signed out, no consent or offline: nothing is sent.
- The cloud turn fails: the farmer gets an honest message, and no other restart.
- Both turns are stored and linked, and the time counts from the first one.
