# Croptimum Blackboard

Share turn context, task state, structured findings, and evidence across workflow stages. Give workers read access to their declared inputs. The [Workflow Executor](../croptimum_orchestration/lib/src/workflow_executor/README.md) validates and commits accepted results.

`WorkflowStateStore` is the shared port declared in `croptimum_contracts`; Blackboard owns its concrete state and persistence implementations. `InMemoryWorkflowStateStore` provides synchronous, process-local state transitions for deterministic composition and tests. It is the fast runtime state and loses everything when the process exits. `DurableWorkflowStateStore` (below) adds restart recovery around it. The SQL design in `docs/architecture/blackboard.sql` remains a proposal; the implemented journal is described below.

Implemented behaviour of `InMemoryWorkflowStateStore` that callers rely on:

- **Retry time.** `recordTaskFailure` with a `retryAt` moves the task to `waiting` and persists `retryAt` on the task record (`TaskRecordSnapshot.retryAt`). `claimTaskAttempt` returns `notReady` while the store clock is before `retryAt`; claiming clears it. The constructor accepts an injectable `clock` (default `DateTime.now`) for deterministic tests. The Executor decides the retry time; the store only enforces it.
- **Turn-scoped cancellation.** A turn is one workflow across revisions. `cancelTurn` for any known revision cancels the head revision and records the cancelled outcome on it. Earlier revisions are left unchanged. An unknown revision still throws `StateError`.
- **Per-turn identity tracking.** Request and invocation IDs used to reject duplicate claims are kept per turn (inside the stored turn), so memory is bounded by live turns instead of growing for the process lifetime. IDs only need to be unique within a turn.

Accepted `TaskOutcome`s carry an `outputDigest` so the store can assign a version to each task output. The task-runner boundary must compute this digest from a canonical typed serialization and verify it before commit; the in-memory store treats the digest as supplied metadata and does not calculate or cryptographically authenticate it.

## Durable store

`DurableWorkflowStateStore` wraps `InMemoryWorkflowStateStore`, which does all the work. Each command the inner store accepts is applied, then written to a `WorkflowJournal` before the call returns. A command that throws is not written, and reads are not written.

**Restart.** On start the journal is replayed into a fresh inner store. Every replayed response is compared with the digest recorded the first time, so a damaged or tampered journal fails with `WorkflowRecoveryException` instead of producing a different history. Tasks that were running when the app stopped are recorded as failed with `interrupted`, so the executor can retry them as new attempts. `unfinishedTurns()` returns each unfinished turn with its stored plan: give `start.plan` to the executor's `advance` to continue it.

**Storage.** `SqliteWorkflowJournal` keeps one row per command in one table, with write-ahead logging, full synchronous writes and a schema version (`PRAGMA user_version`). A file written by a newer version is refused. `InMemoryWorkflowJournal` is for tests.

**If a write fails** after a change was applied, the in-memory state is ahead of the stored one. The store refuses every call until `recover()` rebuilds it from the journal, so the stored history stays authoritative. Nothing is announced for a change that was not stored.

**Value codecs.** A task result's value can be any object, so each value type needs a `ValueCodec` to be stored. `ValueCodecs.standard()` covers the text types (dates, crops, advice). The `ValueCodec` port lives in `croptimum_contracts` ([ADR 0005](../../docs/decisions/0005-value-codec-port-in-contracts.md)); each agent supplies the codec for its own result type (for example `weatherValueCodecs` in `croptimum_agents`) and the app passes them all: `ValueCodecs.standard(extra: [...])`. A result of any other type is refused **before** it is applied, with `UnregisteredValueTypeException`.

**Events.** `watch(turnId, afterRevision, afterSequence)` replays what happened after a position and then streams new events. A new revision restarts the sequence, so a position is a revision and a sequence. Events are published only after the journal write.

**Retention.** `purgeEndedBefore(date)` removes the entries of turns that ended (completed or cancelled) before the date and keeps unfinished turns.

**Measured** on a Windows development PC with the SQLite file on local disk: about 3.5 ms to write one command, and 55 ms to replay 120 commands. These are not yet measured on a phone.

**Not included.** Large files stay outside the journal, as before. The file is not encrypted. One app process owns the file. A journal that grows needs `purgeEndedBefore` to be called, and the app does not call it yet.

## Store findings once

Keep active state in memory and use SQLite for the state needed after a restart. Store one compact record per accepted result version, with its typed finding, consumed input versions, and evidence references. Keep large assets such as photos in private files and store their references. Keep derived state such as the ready queue in memory.

Version independently consumed inputs such as crop, field location, and forecast date. A turn revision identifies the active workflow. The [Dependency Engine](../croptimum_orchestration/lib/src/dependency_engine/README.md) uses each task's declared input bindings and versions to decide which results need to be recomputed.

## Replace the active result on a rerun

Each task has at most one active accepted result in a revision. When a correction makes a result stale, exclude it from the new revision's active view. Once the rerun succeeds, commit the new result version, its consumed input versions, and its active reference together. Check the revision, attempt, and input versions at commit time to reject late results from superseded attempts.

The task snapshot's active-result revision identifies the source revision of a carried-forward result. This lets the current workflow use a verified earlier finding while preserving the original attempt correlation for provenance.

Keep earlier versions available while a previous answer still references them. An unaffected task can carry its existing result reference forward if it passes the reuse checks. If a required result stays unavailable, its consumers stay blocked and synthesis and Judge receive the settled gap.

## Select inputs for the Synthesizer

Keep the versioned task record for validation, selective reruns and debugging. It holds the active typed finding, task metadata such as revision, attempt and execution site, consumed input versions, and evidence references. Keep passage text and its provenance in the evidence record. The finding can retain operation-specific details, such as pest candidates and classifier scores.

Build synthesis input deterministically from the user's current objective and the active results it needs. Select the findings, units, freshness, uncertainty and gaps that affect the answer. Resolve evidence references into short supporting excerpts with source identifiers. The full task record stays available to the workflow. When a rerun replaces the active result, the next prompt uses the new active version.

### Pest identification example

A farmer uploads a photo and asks what damage the pest causes. The Pest Agent produces a supported black cutworm finding. The planned workflow stores the following records.

| Record | Stored data |
|---|---|
| Active pest result | `pest.identify`, task and attempt metadata, consumed `photo@2` and `pestQuestion@1`, outcome `identified`, black cutworm (IP102 ID `18`), and evidence reference `E7`. Candidate scores can also be retained for evaluation. |
| Evidence `E7` | The damage passage, its source profile and locator, pack version and retrieval time. |

The Synthesizer sees only the finding and the excerpt relevant to damage.

```text
Likely pest is black cutworm.
[E7] Larvae can clip young seedlings near the soil surface.
Source is the offline black cutworm profile.
```

For an uncertain photo, pass the uncertainty and any useful alternative labels. If a supported identification has no matching passage, pass the identification and the evidence gap. [Pest Agent result guidance](../croptimum_agents/README.md#blackboard-record-and-synthesis-input)

## Forecast correction example

A farmer asks whether rain will affect field preparation for tomatoes and also asks about early blight. In the [field-review plan](../../docs/contracts/field-review.json), Weather supplies Soil's forecast, while Disease lookup runs on an independent branch.

| Record | What it holds | Declared inputs consumed |
|---|---|---|
| `forecast_date@1` | 17 December | Farmer's request |
| `weather@1` | 12 mm of forecast rain for 17 December, issued at 07:00 on 16 December. Evidence `E1`. | Field location and `forecast_date@1` |
| `soil@1` | Field readiness is uncertain because current soil moisture is unknown. | Field location, crop, and `weather@1` |
| `disease@1` | Early blight lookup finding and evidence reference | Crop and disease topic |

If Soil needs an SLM call, its prompt can be this short.

```text
Assess field preparation for tomatoes on 17 December.
Forecast for this field is 12 mm of rain, issued 16 December at 07:00 [E1].
Current soil moisture is unknown. State what remains uncertain.
```

If the farmer says they meant 18 December, record `forecast_date@2`. Weather reruns and an accepted `weather@2` becomes active for the new revision. Soil reruns using that reference. The revised synthesis and Judge receive the current findings and can reuse `disease@1` if it remains valid. A previous answer can still resolve `weather@1` and its evidence.

Test correction during execution, duplicate replies, and recovery from an interrupted commit. Verify that each new prompt contains only the current result for the affected task and that earlier answers can still resolve their referenced evidence.
