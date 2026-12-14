# M01. Core task contracts

**Package:** `croptimum_contracts` · **Depends on:** M00

## Goal

The shared types every worker, the Registry, the Executor and later the Cloud Bridge use: task requests and results, errors, evidence, artifacts, worker capabilities and the worker interface. Plain Dart, no dependencies beyond the SDK.

## Read first

- [conventions.md](../conventions.md) (all of it)
- [runtime.md](../../../contracts/runtime.md) sections 2–4 (the source for most fields; take only what's listed below)
- [contracts README](../../../../packages/croptimum_contracts/README.md)
- README decisions D1–D8 and conflict C5

## Files to create

All under `packages/croptimum_contracts/lib/src/`. Keep the existing `execution/execution_mode.dart` and `workflow/judge_decision.dart`.

| File | Contents |
|---|---|
| `json/decode_exception.dart`, `json/json_reader.dart` | As in conventions.md section 3, plus `JsonWrite` helpers for timestamps (`toUtcIso(DateTime)`) |
| `execution/execution_site.dart` | `enum ExecutionSite { local, cloud }` with `wireName` / `fromWire` |
| `execution/clock.dart` | `abstract interface class Clock { Duration get elapsed; DateTime nowUtc(); }` and `SystemClock` (Stopwatch + `DateTime.now().toUtc()`) |
| `execution/deadline.dart` | `Deadline` built from a `Clock` and a budget: `remaining`, `isExpired`, `Deadline.after(Duration, Clock)` |
| `execution/cancellation.dart` | `CancellationToken` (`isCancelled`, `whenCancelled` future) and `CancellationSource` (`cancel()`, `token`) |
| `tasks/correlation.dart` | `Correlation` |
| `tasks/task_input.dart` | `sealed class TaskInput`: `TextInput(String)`, `ArtifactInput(ArtifactRef)`, `PayloadInput(TaskPayload)` |
| `tasks/artifact_ref.dart` | `ArtifactRef` |
| `tasks/task_request.dart` | `TaskRequest` |
| `tasks/task_status.dart`, `tasks/task_error.dart` | `TaskStatus`, `TaskErrorCode` (with `isRetryable`), `TaskError` |
| `tasks/task_payload.dart` | `abstract interface class TaskPayload { String get payloadType; Map<String, Object?> toJson(); }` and `PayloadDecoders` (map of `payloadType` → decode function) |
| `tasks/task_result.dart` | `TaskResult` with named constructors `ok`, `partial`, `failed`, `cancelled` |
| `evidence/evidence_reference.dart`, `evidence/claim.dart` | `EvidenceReference`, `EvidenceKind`, `Freshness`, `Claim` |
| `agents/agent_capabilities.dart` | `AgentCapabilities`, `ExecutionLane` |
| `agents/availability.dart` | `Availability` |
| `agents/validation_result.dart` | `ValidationResult`, `ValidationIssue` |
| `agents/execution_context.dart` | `ExecutionContext` (not JSON) |
| `agents/agent_worker.dart` | `AgentWorker` interface |
| `ports/port_exception.dart` | `PortException`, `PortErrorCode` (`unavailable`, `corrupt`, `timeout`, `invalid_argument`) |

Export all of these from `lib/croptimum_contracts.dart`.

## Field specifications

`?` = optional. Strings are non-empty. Lists default to bound 32.

```text
Correlation      v: int (must be 1), turnId, revision: int ≥ 1, taskId (^t[1-8]$),
                 attempt: int ≥ 1, requestId, op (^[a-z]+\.[a-z_]+$), site: ExecutionSite,
                 implId
ArtifactRef      id, sha256 (64 lowercase hex), mime (image/jpeg|image/png|image/webp),
                 bytes: int ≥ 1
TaskInput JSON   {"kind": "text", "value": "..."} | {"kind": "artifact", "value": ArtifactRef}
                 | {"kind": "payload", "payloadType": "...", "value": {...}}
TaskRequest      correlation, inputs: Map<port, TaskInput> (port ^[a-z][a-zA-Z]*$, max 8),
                 deadlineAt: timestamp, locale (BCP 47, e.g. "en", "si", "ta")
TaskErrorCode    invalid_input, unsupported, denied, incompatible, bad_result, conflict,
                 unavailable, pressure, timeout, rate_limited, network, interrupted,
                 auth, cancelled, stale
                 isRetryable = unavailable, pressure, timeout, rate_limited, network,
                 interrupted
TaskError        code, retryAfterMs?: int ≥ 0, field?
TaskStatus       ok, partial, failed, cancelled
TaskResult       correlation, status, payload?: TaskPayload, evidence: EvidenceReference[],
                 gaps: string[] (^[a-z]+\.[a-z_]+$), error?: TaskError, producedAt,
                 implementationVersion
                 JSON adds "payloadType" next to "payload" when a payload is present
EvidenceKind     document, observation, forecast, model, user
Freshness        current, dated, expired, unknown
EvidenceReference id, sourceId, sourceVersion, kind, locator, retrievedAt,
                 issuedAt?, validUntil?, extract? (≤ 512 chars), freshness
Claim            id, text (≤ 512 chars), evidenceIds: string[] (1..8)
ExecutionLane    slm, vision, deterministic, cloud
AgentCapabilities agent, op, implId, implementationVersion, site, lane,
                 contractVersion: int (1), ports: Map<port, portType>,
                 requiredPorts: Set<port>, payloadType, requiredModels: string[],
                 requiredPacks: string[], resourceProfileKey?, supportsCancel: bool
                 portType ∈ text, artifact, payload:<PayloadType>
Availability     implId, generation: int ≥ 0, ready: bool, reason?, observedAt
ValidationIssue  code, path
ValidationResult ok: bool, issues: ValidationIssue[] (ok ⇔ issues empty)
ExecutionContext deadline: Deadline, cancellation: CancellationToken, clock: Clock
AgentWorker      AgentCapabilities get capabilities;
                 Future<ValidationResult> validateRequest(TaskRequest request);
                 Future<TaskResult> executeTask(TaskRequest request, ExecutionContext context);
```

## Invariants (enforced in constructors and decoders)

- `TaskResult.ok`: payload required, error absent, gaps may be empty.
- `TaskResult.partial`: payload required, at least one gap, error absent.
- `TaskResult.failed`: error required, payload absent, error code not `cancelled`.
- `TaskResult.cancelled`: error with code `cancelled`, payload absent.
- Every `Claim.evidenceIds` entry in a payload must match an `EvidenceReference.id` in the same result. `TaskResult` checks this through a `List<Claim> get claims` getter that payload types may implement (add `abstract interface class HasClaims`).
- Evidence IDs are unique within a result.
- `TaskResult.fromJson(json, PayloadDecoders decoders)` rejects an unknown `payloadType` and a `payloadType` without a payload, and vice versa.
- `TaskRequest.fromJson` needs `PayloadDecoders` for `PayloadInput`.

## Tests (`packages/croptimum_contracts/test/`)

- `JsonReader`: each rejection rule in conventions.md section 3, with the reported path.
- Round trip (`fromJson(toJson(x))` gives equal JSON) for every JSON type, plus one golden fixture file per type in `test/fixtures/`.
- `TaskResult`: each status invariant rejected when violated, both through constructors (`ArgumentError`) and decoding (`DecodeException`); claim-evidence mismatch; duplicate evidence IDs; unknown payload type.
- `Correlation`: bad task ID, bad op format, attempt 0, version 2.
- `TaskErrorCode.isRetryable` for every code.
- `Deadline` and `CancellationToken` with a fake clock.

## Acceptance criteria

- No imports outside the Dart SDK in `lib/`.
- `dart analyze` clean; `dart test` passes in `packages/croptimum_contracts`.
- The package README lists the implemented types and says the fields follow D7 (minimal; digests and read versions later).

## Reviewer notes

- Check C5: `AgentWorker` is in contracts.
- Check that no decoder accepts unknown keys (every decoder ends with `done()`).
- Check `toJson` omits absent optionals.
- After review, share the contract files with the team for review before M02 builds on them (D8).

## Commits

- `feat(contracts): add strict JSON reader and decode errors`
- `feat(contracts): add task request, result, error and evidence types`
- `feat(contracts): add worker interface and capability types`
- `docs(contracts): describe implemented task contracts`

## Notes from implementation (14 December 2026)

- **Capability checks:** `AgentCapabilities` accepts any `contractVersion >= 1` and does not check that `requiredPorts` is a subset of `ports`. The Registry rejects both (`invalid_capabilities`, M02), so it can still receive and report an incompatible record.
- **Locale:** must match `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`, a simplified BCP 47.
- **Ports:** a payload port type is `payload:` followed by letters and digits. `AgentCapabilities.ports` and `requiredPorts` allow 8 entries, like request inputs; its `op` uses the `Correlation.op` pattern.
- **Text input:** limited to 4096 characters. runtime.md allows 5,000 for a `question`; raise the limit when synthesis needs it.
- **Failed and cancelled results** may carry evidence and gaps.
- **Timestamps:** constructors reject non-UTC values; encoding drops anything finer than a millisecond.
- **Deadline:** `remaining` never goes below zero; a zero or negative budget is already expired.
- **Added file:** `json/field_rules.dart` (not exported) holds the rules constructors and decoders share.
- **Lock file:** `pubspec.lock` is committed as regenerated by Flutter 3.50.3 after adding `test`, including the `test_api` and `listen` changes M00 left out.

## Review fixes (14 December 2026)

- **Timestamps:** constructors also reject years outside 0000–9999, which RFC 3339 cannot hold, so every accepted value can be written and read back.
- **Claims:** repeated `evidenceIds` are rejected, by the constructor and the decoder.
- **Capabilities:** `op` must start with `<agent>.`, checked by the constructor and the decoder. `contractVersion >= 1` stays as decided above.
- **Documentation:** every public member has a doc comment, checked once with the `public_member_api_docs` lint. The lint is not enabled in the repository.
- **Tests:** added cases for an omitted `Availability.reason`, a non-UTC `observedAt`, `requireEnum`, explicit `null` on required fields and on `optionalObject`.
- **README:** the contracts README cites decision D7.
