# ADR 0023: Let the cloud write the answer of a hybrid turn

Status: **Accepted for the prototype.** Date: 25 December 2026.

## Context

The cloud's tasks return findings that are written for a larger model than the phone's. `POST /edge/finalizations` writes and judges an answer from the phone's whole blackboard. The executor already has one port for this, `WorkflowFinalizer`, so the turn stays the phone's: the cloud proposes, the executor decides.

## Decision

1. `CloudFirstFinalizer` wraps the phone's finalizer. It asks the cloud only when the turn is hybrid, the cloud has not failed in it, at least one result was accepted, and:
   - no task used the location, unless location sharing is on (a result can show coordinates, such as a forecast's source line);
   - no result of the phone's disease agent carries official products, which the server's disease finding has no field for.
2. **The board** holds every task with its accepted result or a gap. Results go back as received: all findings with unchanged text, and of each source only the wire's fields. A failed task is a gap, sent as a code `agent.code`, never as words. Inputs go with the location rounded to two decimals. A photo and its reference are never sent.
3. **A pass is shown as the cloud wrote it,** not reworded on the phone and **without the phone's facts below it** (a product decision, unlike [ADR 0020](0020-answer-the-question.md)). Below it come one `Source:` line for each distinct citation the text does not already name and, for a partial answer, a line saying so. If the text names a banned or restricted pesticide, the phone writes the answer instead.
4. **Revise** returns the named tasks to the executor. The cloud is told how many revisions remain (`judgeRevisions`, 2), and a `revise` when none remain is refused.
5. **Anything else** (an error, a failure, a malformed reply) means the phone's finalizer writes the answer in the same turn. `incompatible` says that two results cannot be written up together and does not mark the cloud as failed; other failures do.
6. **Time.** At most 45 s, and never so long that less than 30 s of the turn is left for the phone.
7. **The record.** `AssistantAnswer.answeredBy` says whether the cloud or the phone wrote the final answer or the reason for none; the screen shows it. It is null when the farmer has not switched the cloud on.
8. The sending rules are one class, `CloudSender`, shared with the task runner.

## Consequences

- The farmer's question and what was found leave the phone whenever the switch is on. That includes what the phone's own agents found, even about a photo that is not shared. The switch says so.
- A cloud-written answer is checked by the cloud's judge only. The phone checks its form, its time and the pesticide list, not its numbers.
- The evidence shown under a cloud answer is its citations. The task cards still show the phone's own lines for each task.
- The site that wrote the answer is not stored with the turn; only the text is.
- A revision can run more tasks than the cloud named: the executor repeats any task that depends on one, and any whose evidence has unknown freshness, such as a guide passage.
- Not run against the real backend.
