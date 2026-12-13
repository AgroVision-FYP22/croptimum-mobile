# Execution, corrections and durable state

**Earlier proposal.** State names, budgets and database details below illustrate one possible implementation. See the [orchestration package guide](../../packages/croptimum_orchestration/README.md) for current component boundaries.

## Authority and identity

The Chat Repository allocates a session and turn. Resolve consent before sending data. A phone-owned turn has an immutable owner, mode and original question. A correction of its latest answer creates a new revision under the same owner. An ordinary follow-up creates a child turn. Cloud chat records a correction as a new server exchange. Preserve that distinction on import. Serialize active turns per session and use one writer per database.

A revision freezes the plan, user inputs, active policy, model and pack manifests. A task ID identifies one logical node within a plan. A fresh invocation UUID identifies one evaluation of the node. A new physical attempt has a new request UUID and incremented attempt number. A retransmission of the same bytes keeps its request UUID. A user edit creates a revision. A Judge repair stays in the revision and creates new invocations for affected nodes. A pure retransmission never resets an execution budget.

## State machines

Before ownership, a request is `draft → resolving → admitted | awaitingConsent | declined`. Consent returns to resolving with an explicit policy update. Declining sends nothing. Only admitted work enters the turn tables.

| Phone revision state | Legal next states and condition |
|---|---|
| planning | validating on proposal, judging for a fixed limitation or clarification template |
| validating | running on a valid graph, judging for a reviewed direct/clarification template, planning for one deterministic fallback |
| running | synthesizing once relevant outcomes settle, judging for a mandatory gap, suspended on a recoverable block |
| suspended | running after revalidation, judging on exhausted wait with a known gap |
| synthesizing | judging with a draft or a checked failure template |
| judging | repairing on actionable REVISE, finalizing on PASS or ABSTAIN |
| repairing | running or synthesizing after invalidation, judging with a limitation template if no repair exists |
| finalizing | completed, abstained or needsInput after one durable publication |
| recovering | planning, validating, running, suspended, synthesizing, judging, repairing or finalizing from the last consistent boundary |

Start at planning for a new question or validating for a confirmed correction with a reusable plan. If a required read changes during synthesis, judging or finalization, fence the draft and return to running after invalidation. If there is no time for the affected path, use a checked limitation or time out. Never publish against an expired read.

Any nonterminal phone revision may transition to cancelled, failed, timedOut, superseded or recovering. No exit from a terminal revision. A correction or a reply to clarification creates a successor with a compare-and-swap on the head, preserving the old transcript. If a correction races finalization, the first transaction determines whether the old answer is recorded. Never mutate an already published answer in place. For server-owned turns the local mirror uses the [bridge states](../contracts/bridge.md).

| Task state | Allowed successors |
|---|---|
| pending | ready, skipped (false guard or optional gap), blocked (required input unavailable), reused (validated prior output) |
| ready | dispatched, waiting, skipped (optional), failed |
| dispatched | running, checking (fast reply), waiting, failed, timedOut |
| running | checking, waiting, failed, timedOut |
| checking | succeeded, partial, waiting, failed |
| waiting | ready, failed, timedOut, skipped (optional) |
| invalidated | pending under fresh invocation |
| succeeded, partial, reused, skipped, blocked, failed, timedOut | settled for this evaluation. Only explicit invalidation while revision is active can reopen them |
| cancelled | terminal |

Any unsettled task may be cancelled or timed out. Any live or settled non-cancelled task can be invalidated by a changed read or targeted repair. Close the old attempt first. A retryable failure enters waiting directly with the reason on the attempt. An exhausted attempt enters a settled state. No implicit retries of settled failures. All transitions check the source state, revision and current attempt in the writer transaction.

## Dependency Engine and waves

`compile(plan)` builds adjacency, reverse edges and unresolved port counts. `ready(snapshot)` evaluates guards and checks each consumed value. `accept(commit)` updates direct consumers. `invalidate(changes)` uses actual readers and graph edges. A producer with a missing port cannot unblock its consumer. In v1 only succeeded or reused complete payloads satisfy ordinary edges. Partial results inform synthesis of covered facts and gaps. An incomplete required objective gets a limitation or clarification, never a complete success.

- A wave is the set ready at one scheduler pass. Dispatch mandatory tasks first, then earliest deadline and stable task ID. Recompute readiness after **each** commit. One serialized scheduling loop claims tasks before dispatch. No global sibling barrier. Synthesis joins all mandatory outcomes and optional tasks until their cutoff. One atomic state change prevents duplicate synthesis. Only the latest verified draft reaches Judge.
- Start with two local tool slots and two delegated requests. One heavy local slot covers both vision and SLM. The memory lease can further reduce concurrency. A queued task holds no native buffers. A slow sibling cannot block unrelated descendants. Expire optional work at the earlier of its own deadline or the start of the finalization reserve and record its absence. Never silently drop an explicit objective.
- Pilot envelope is 180 s total per revision including queue, waits and retries. Reserve the last 45 s for synthesis and Judge. Cap planning at 25 s, local tools at 10 s, vision at 20 s, local finding extraction at 25 s, delegated execution at 45 s, synthesis at 30 s and Judge at 15 s. Clip each operation to remaining phase time. A repair may only run if its estimated path still fits. Use monotonic time live and persist absolute expiry for recovery. Handle a clock rollback conservatively by expiring uncertain deadlines and rechecking dated evidence.
- At most two execution attempts per invocation, one Judge repair round per revision and one fallback plan. Retry only transient errors with 500 ms backoff or a longer server delay if it fits. Pause only while recovery fits. The reserve triggers cancellation of outstanding specialists, gap propagation and limitation handling. An expired total deadline terminates without releasing a draft.
- Cancellation propagates from revision to tasks, native generation and bridge. Fence writes immediately and request cooperative stop. Release resources on actual completion. A detached job cannot publish. A failure of one branch cancels only consumers that can no longer run. User cancellation stops the entire group.

## Reads, invalidation and human intervention

Show a projection of validated steps, source dates, dependencies, uncertainty and reuse. A user can amend the crop, photograph, location, requested date, topic or a confirmed fact linked to a visible specialist. Expose the affected steps before applying an edit. A disputed model finding is a user hypothesis linked to the target, never verified ground truth. Recheck it against evidence. If no supported input captures the dispute, ask for clarification. Private prompts, reasoning traces, rejected drafts and Judge objections are excluded.

```text
edit(expectedHead, changes):
  reject stale head or unknown target
  open successor, copy unchanged bindings and validated read sets
  bump versions of changed values and presence flags
  seed = readers(old refs) ∪ changed guards ∪ explicitly challenged tasks
  dirty = transitive consumers(seed) including draft and Judge
  for each node in topological order:
      reuse only if outside dirty, complete, still authorized, fresh,
        same operation, relevant policy, input versions and implementation contract
      otherwise reset node and propagate through its consumers
  persist bindings, reuse records and new head together
  cancel fenced attempts, notify cache host, schedule ready nodes
```

Check for changed intent, unsupported crop or changed plan topology first. Replan if required and conservatively rerun when equivalence cannot be proved. Include template, tool, model, pack, evidence, time window and policy versions as reads. Record absence and guard reads too. A bulk read depends on the entire value. Record preliminary reads at dispatch and retain observed reads at acceptance. If an observed version changes while running, reject the result and invalidate affected work before another dispatch. Recheck time windows and revocations immediately before publication. A stale answer in history remains dated.

**Fixture trace.** `t1` consumed photo v1 and crop v1. `t2` consumed point v1, date v1 and forecast issue v4. Crop v2 invalidates `t1 → synth → judge`. Copy `t2` into the successor only while issue v4 covers the requested day. If the forecast also expires, refresh `t2` or expose the gap. A delayed success for old `t1` is discarded even when the payload looks plausible. Compare the new judged result with a full replay using the same frozen sources. See [KV validity](policies.md) for the independent prefix check.

### Dependent branch test

The [field review plan](../contracts/field-review.json) combines a dated forecast, a soil interpretation conditioned on that forecast and a separate named-disease question. The lookup can use a local or remote model. Run the same plan with both completion orders.

| Event from the same initial revision | Expected work | Preserved work |
|---|---|---|
| Forecast finishes while lookup is running | Release soil immediately if a slot is free. Join for synthesis only when both branches settle. | Running lookup stays claimed once |
| Farmer changes the date | Forecast, soil, synthesis and Judge | Disease lookup |
| Farmer changes the crop | Soil, disease lookup, synthesis and Judge | Forecast if still current |
| Farmer changes only the named topic | Disease lookup, synthesis and Judge | Forecast and soil |
| Forecast is missing or expires without a replacement | Block soil, judge a limitation, record incomplete objectives | Independent lookup findings retain their own source dates |

## Judge contract

`Verdict={decision:PASS|REVISE|ABSTAIN, issues:Issue[]}`. `Issue={code,target,refs:Ref[],action}`. Target is a known task or `synth`. Codes are `missing, stale, contradiction, ungrounded, uncertain, policy, format`. Actions are `refresh, rerun, redraft, ask, stop`. Validate the combination against the current graph. Invalid decisions produce a checked abstention.

1. Mandatory deterministic checks cover all branches including direct replies. Verify required coverage, identity, units, exact source values, evidence dates, claim links, visual gates, declared limitations and language. Check crop, region and time before comparing findings. Preserve disagreements between comparable authoritative records. A model score cannot settle them.
2. PASS requires no unresolved mandatory gaps or unsupported claims. Optional omissions must be explicit. Semantic review may veto a draft. On review failure permit only a fully checked deterministic template or abstain.
3. REVISE needs at least one fixable issue within budget. Refresh stale evidence at its producer, rerun a named faulty specialist or redraft unsupported prose from still-valid findings. Take the union of affected descendants, consume the one repair allowance and rejudge. No valid target, repeated issue or failed repair leads to ABSTAIN.
4. ABSTAIN discards the draft. Finalize a localized limitation with the missing evidence and a specific next input where useful. `ask` ends as needsInput. Never show unsupported advice. Only the Executor writes the terminal message.

## Blackboard and recovery

[SQLite DDL](blackboard.sql) is a storage design for one private vault. `snapshot(turn,rev)` returns immutable in-memory bindings. `read(ref)` checks access and records the read. `commit(expectedHead,expectedState,attempt,delta)` serializes all writes. `watch(afterSeq)` replays committed public events then streams by sequence with deduplication. The UI can rebuild from a snapshot after compaction.

- Entries are immutable versioned context, guard, result, evidence, manifest, gap, draft or verdict objects. Binding maps logical keys to current versions. Plan edges live in the validated plan. Dependency rows record actual consumed versions. Artifact files live outside SQLite. Stage, digest and atomically rename private files before committing references. Sweep unreferenced files after recovery.
- Use one SQLite writer, WAL and foreign keys on every connection. In one transaction verify current head, active invocation, request, digest, unexpired lease/deadline, schema, authorization and all read versions. Insert accepted entry, bindings, dependencies, attempt outcome, task transition and event. Finalization also writes the transcript, citations and consented outbox item atomically. Update the in-memory mirror and notify only after commit. If post-commit publication fails reload from SQLite. Duplicate accepted results are no-ops. Conflicting bytes under one request ID are quarantined.
- On restart migrate by increasing `user_version` in tested transactions with a protected backup. Reject unknown newer versions. Roll back failed upgrades without deleting history. Restore the head and counters, verify attachments and pinned versions, replay the durable state and fence in-flight local attempts. Resume pure work within the remaining budget. Reconcile remote attempts by ID first. Rebuild lost KV from artifacts. Recover finalization from the unique message record. A full disk or failed commit must leave the old state authoritative.
- Pilot retention keeps transcript and citations until deletion. Keep workflow details and private attachments for 30 days after completion unless explicitly saved, unpin unused packs, purge transient drafts once settled and compact acknowledged public events after seven days. Remove a revision as a unit only after preserving all referenced bindings or disabling replay. Mark older answers read-only when evidence or attachments are gone. Deletion removes private files, dynamic KV and local data, with only the minimum tombstone retained for outstanding sync. Do not resurrect deleted records from late results.
