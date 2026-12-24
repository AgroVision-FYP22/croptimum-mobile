# Runtime contracts • v1

**Earlier proposal.** The [current Planner guide](../../packages/croptimum_orchestration/lib/src/planner/README.md) describes the compact specialist graph direction. The schema and fields on this page are reference material for future contract design.

Applies to phone-owned turns. [JSON Schema](plan.schema.json) checks the shape of the Planner output. The semantic checks below are mandatory even with constrained decoding. [Leaf and rain](leaf-rain.json) is a valid proposal for two independent tasks.

## 1. Planner → validated graph

`Planner.propose(boundedQuestion, availableSlots, operationCatalog, visibleTargets) → Plan`. Normalize locale, resolve relative dates using the field's timezone and the recorded request instant, and keep the original question immutable. Supply slot names and presence, never file paths, credentials or implementation IDs. Explicit corrections from a visible step and exact greeting templates bypass inference. Otherwise allow one constrained generation. No hidden retry loop.

- Accept one UTF-8 object up to 8 KiB. Reject duplicate keys before conversion to a map, trailing text, markdown fences, invalid numbers, unknown fields and unsupported versions. Only `v=1` is supported. A future breaking change requires explicit new decoders, migrations and golden fixtures. Reject unsupported peers before dispatch.
- `direct_reply` selects a localized static template, then Judge. `clarify` returns a checked question for the named missing slot. `correct` refers to one visible specialist of the latest answer. The confirmed replacement comes from the user, never a model-suggested fact. Ask for confirmation if the target or value is ambiguous. A new question plus edit requires a fresh plan.
- `dispatch` contains 1–8 tasks. `op` is `agent.operation`. A task writes exactly `<id>.out` of the fixed type below. Input port → source mappings are the only data edges. `ctx.x` must bind to the same named port. `tN.out` binds a typed producer, even if listed later. No free-form expressions, implicit peer reads, generated URLs, site choices or model-supplied identifiers outside the schema.
- Require unique IDs, at least one mandatory task, and no duplicate equivalent tasks. Check exact port sets, types, ownership, declared output, registry compatibility, guard and coverage. Reject unknown, self or cyclic references by topological sort. Limit graph depth to four specialist tasks. A mandatory task cannot consume an optional task. Every explicit user objective is mandatory. A rule-based intent check must flag missing obvious objectives, for example an explicit weather request with no weather operation. Clarify uncertain coverage.
- `always` is unconditional. `has_photo` and `has_point` are allowed only on optional tasks, and read their respective presence flags. A false guard records a versioned skip. Re-evaluate on edits. Check missing values for enabled tasks only. A missing required user input prompts clarification. Invalid structure or an unavailable planner permits one independent deterministic template from a reviewed intent catalog if it fully matches, revalidated from scratch. Otherwise ask for scope or abstain. Never execute the valid-looking part of a rejected plan.
- Compile `synth` and `judge` as reserved tasks. Synthesis consumes the objective, ordered outcomes and evidence. Judge consumes that same material and the draft. Direct and clarification templates use a runtime draft and Judge only. For a required gap produce a limitation draft for Judge. A worker may report a missing capability. No unvalidated graph expansion or worker-to-worker dispatch in v1.

## 2. Operation catalog

All specialist outputs include the common result envelope below. `[]` denotes a list, `?` an optional field. All ports are required unless marked. Logical output tags stay stable across sites. The site column describes intended compatibility after implementation.

| Operation | Ports | Output tag and body | Sites |
|---|---|---|---|
| `disease.identify` | photo, crop | `Disease` {crop, candidates:Candidate[], gate, symptomIds:string[], findings:Claim[], needsInput?, pestSuspected?:bool, discriminator?:Claim} | local, delegated |
| `pest.identify` | photo, crop? | `Pest` {candidates:Candidate[], gate, groupOnly:bool} | local, delegated |
| `disease.lookup` | topic, crop, history? | `Guidance` {subjectId, crop, sections:GuidanceSection[], passageIds:string[], findings:Claim[]} | local, delegated |
| `pest.lookup` | topic, crop?, history? | `Guidance` {subjectId, crop, sections:GuidanceSection[], passageIds:string[], findings:Claim[]} | local, delegated |
| `soil.profile` | point, crop?, context? | `Soil` {zone?:string, samples:Sample[], passageIds:string[]} | local, delegated |
| `weather.forecast` | point, date | `Forecast` {date, rainMm?:number, lowC?:number, highC?:number} | local snapshot, delegated |
| `history.read` | session | `History` {turnRefs:string[], confirmedFacts:Fact[]} | local |
| `synthesis.compose` | question, outcomes, evidence | `Draft` {text, claims:Claim[], gaps:string[]} | local |
| `judge.evaluate` | question, outcomes, evidence, draft | `Verdict` per [Judge rules](../architecture/execution.md) | local |

`history` accepts only History. `context` accepts only Forecast and is for a weather-conditioned soil interpretation. Dependency outputs are supplied as actual typed values or authorized resolvable references. No automatic forwarding of a transcript. Restrict history-bearing tasks to local unless a future redacted contract is added.

**Value dictionary.** Unmarked scalar fields are nonempty strings. IDs are opaque and case sensitive. `photo` is an Artifact, `crop` a supported canonical ID, `topic` a confirmed term up to 256 characters, `point` is {latE6:int,lonE6:int,zone:string} within geographic bounds and an IANA timezone, `date` is local YYYY-MM-DD, `session` an owned UUID. `question` is at most 5,000 characters. `outcomes` are validated results or terminal gap records, in task ID order. A task's bounded question is built only from its ports and the operation template. Passing the complete user question to each specialist would create undeclared dependencies.

- `Candidate={subjectId,visualLabel,score:number,calibrationId?:string}`, up to three, highest score first, with `score` from 0 to 1. `gate=accepted|uncertain|out_of_scope`. Scores without measured calibration are ranking values.
- `Disease`: `accepted` and `uncertain` need a candidate. `findings` holds up to six claims and is empty when `out_of_scope`. `needsInput=photo|crop` is allowed only when `out_of_scope` with no candidates. `pestSuspected` is omitted when false. `discriminator` says how the top two candidates differ and is allowed only when `uncertain` with at least two.
- `Guidance`: up to three `passageIds` and three `findings`. `sections` lists the sections the returned passages came from, so it is empty when none were found. `GuidanceSection=symptoms|cause|conditions|prevention|cultural_control|resistant_varieties`; there is no chemical control section. `DiseaseKnowledge.treatments` returns products and doses as rows (ADR 0017). Neither `sections` nor `passageIds` repeats.
- The `Disease`, `Guidance` and `Candidate` shapes above are implemented in `croptimum_contracts`; the reasons are in [ADR 0003](../decisions/0003-contracts-logging-and-placement-boundaries.md) and the [M03 spec](../plans/placement-and-disease-agent/milestones/M03-disease-contracts.md). The pest operations are not implemented, and whether `pest.lookup` can omit `crop` from its `Guidance` is still open.
- `Sample={property,value:number,unit,depthCm:int,sourceId}`. Require at least one actual reading for a numeric claim. Missing values are absent, never inferred zero.
- `Fact={key,value,version:int,sourceId}` for allowlisted scalar user facts. `Claim={id,text,evidenceIds:string[],taskIds:string[]}`. Every factual span has support. `Artifact={id,sha256,mime,bytes:int}`, resolved privately by site. A delegated artifact uses a scoped upload handle as `id`. No raw image in JSON.
- `EvidenceReference={id,version:int,taskId,sourceId,sourceVersion,kind,locator,sha256,retrievedAt,issuedAt?,validFrom?,validUntil?,region?,unit?,extract?,freshness}`. Kind is document, observation, forecast, model or user. Locator is a safe page, section or record key. Each delegated document claim requires a shareable supporting extract of at most 512 characters or a locally resolvable pinned passage. Freshness is current, dated, expired or unknown and is recomputed at use. Record observation time as `issuedAt`. Time-sensitive claims require an applicable window and issue time. Evidence IDs are unique within the revision and resolve to immutable records.

## 3. Execution boundary

Use JSON objects with the exact fields below. Use UTC RFC 3339 with milliseconds for instants, positive integers for versions and attempts, UUIDs for session, turn, invocation and request IDs, lowercase hexadecimal SHA-256 digests, integer bytes and milliseconds. Nonfinite numbers and extra fields fail. Collections are bounded to 32 items each except the shorter explicit limits. Limit each serialized request and result to 64 KiB, excluding private artifacts. Canonical hashes use [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785) over UTF-8. Partition all keys by authenticated account or guest vault.

```text
Ref             = {key, version:int, sha256}
Correlation     = {v:1, sessionId, turnId, revision:int, taskId, invocationId,
                   requestId, attempt:int, op, site:local|cloud, implId, inputDigest}
TaskRequest     = {correlation:Correlation, inputs:port→typed value,
                   reads:Ref[], deadlineAt, locale, feedback?:Issue[]}
TaskResult      = {correlation:Correlation, status, payloadType?, payload?,
                   reads:Ref[], evidence:EvidenceReference[], gaps:string[],
                   error?:Error, producedAt, implementationVersion}
Error           = {code, retryAfterMs?:int, field?:string}
Progress        = {requestId, sequence:int, stage:queued|running|validating}
ValidationResult= {ok:bool, issues:[{code, path, taskId?}]}
ExecutionContext= {deadlineMonotonicMs:int, cancellation:CancelToken,
                   snapshot:ReadOnlyView, tools:ToolHost, limits:Limits,
                   report:ProgressSink, site, leaseId}
Limits          = {maxExtraBytes:int, maxInputTokens:int, maxOutputTokens:int,
                   maxToolCalls:int, maxTransferBytes:int}
```

`ExecutionContext` is process-local. Snapshot grants only declared reads. The host records additional tool, pack, prompt and model versions. The digest covers `{op,inputs,reads,locale,feedback,policyVersion}` with refs sorted by key, absent feedback normalized to `[]` and policy version pinned in the workflow. For remote work calculate it over the actual permitted projection and include the policy version in the bridge wrapper. Store local source dependencies separately. Each result echoes the full correlation and supplied refs. Additional source versions need verified evidence or a trusted local read trace. Progress is advisory and strictly increasing per request.

`status=ok|partial|failed|cancelled`. Require matching payload and tag for ok/partial. Partial requires gaps and may support only explicitly covered claims. Failures and cancellations carry an error and no payload. Unsupported agents, unknown tags, mismatched versions, duplicate refs, nonsensical units/ranges, inaccessible evidence, unauthorized fields or unexpected results never commit as success. `invalid_input, unsupported, denied, incompatible, bad_result, conflict` are terminal for that request. `unavailable, pressure, timeout, rate_limited, network, interrupted` permit bounded recovery. `auth` allows one refresh. `cancelled, stale` fence the attempt. Evidence insufficiency is a visible gap, never a successful empty diagnosis.

## 4. Registry and dispatch

```text
AgentCapabilities = {agent, op, implId, implementationVersion, site,
  contractVersion:1, ports:port→type, payloadType, tools:string[],
  packs:string[], modelId?, locales:string[], coverageId, qualityProfileId,
  resourceProfileId, privacyClasses:string[], supportsCancel:bool, pure:true}
Availability = {implId, generation:int, ready:bool, reason?, observedAt}
```

One immutable record per implementation and operation. Versioned resource profiles give peak incremental bytes including scratch, input limits, latency and energy by bucket. Coverage profiles supply crop/region/date and supported class sets. Reject duplicate registrations and signature mismatches at bootstrap. Availability is a separate generation counter updated by pack, capability and connectivity events. A missing profile disables unmeasured heavy inference outside an instrumented pilot.

1. `Registry.match(op, ports, policy, snapshot)` filters exact types/version, installed assets, role, permissions, locale, quality floor and live availability. [Placement](../architecture/policies.md) ranks feasible sites. Resolve equal scores by current valid preference, then local, then lexical implementation ID.
2. `Dispatcher` rechecks generation, acquires the resource lease, freezes input versions and registers the attempt atomically. A race releases the lease and re-resolves within the same deadline. No match means clarify missing inputs, wait for recoverable conditions or report an explicit gap.
3. `AgentWorker.capabilities` describes the worker. `validateRequest(request) → Future<ValidationResult>` validates preconditions without side effects. `executeTask(request, context) → Future<TaskResult>` uses only preset tools with typed arguments. Catch adapter exceptions as typed errors. Workers never own writable workflow state. Validate the returned object again before the single-writer commit. Release the lease only after outstanding native work stops.
