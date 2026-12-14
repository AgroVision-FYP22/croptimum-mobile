# Croptimum contracts

Start here for types that cross package boundaries. It is plain Dart with no dependencies beyond the SDK.

## Implemented

| Folder under `lib/src/` | Types |
|---|---|
| `json/` | `JsonReader`, `JsonWrite`, `DecodeException` |
| `execution/` | `ExecutionMode`, `ExecutionSite`, `Clock`, `SystemClock`, `Deadline`, `CancellationSource`, `CancellationToken` |
| `workflow/` | `JudgeDecision` |
| `tasks/` | `Correlation`, `TaskInput` (`TextInput`, `ArtifactInput`, `PayloadInput`), `ArtifactRef`, `TaskRequest`, `TaskResult`, `TaskStatus`, `TaskError`, `TaskErrorCode`, `TaskPayload`, `PayloadDecoders` |
| `evidence/` | `EvidenceReference`, `EvidenceKind`, `Freshness`, `Claim`, `HasClaims` |
| `agents/` | `AgentWorker`, `AgentCapabilities`, `ExecutionLane`, `Availability`, `ValidationResult`, `ValidationIssue`, `ExecutionContext` |
| `ports/` | `PortException`, `PortErrorCode` |

The fields follow decision D7 of the [implementation plan](../../docs/plans/placement-and-disease-agent/README.md#2-settled-decisions): contracts start minimal, with only what the components being built now need. Input digests and read versions from the [runtime contracts](../../docs/contracts/runtime.md) are added when the Workflow Executor needs them. No payload types exist yet.

The team has not yet reviewed these contracts.

## Planned

| Folder under `lib/src/` | Shared concepts |
|---|---|
| `domain/` | Crops, disease and guidance payloads |
| `ports/` | Leaf image analyzer and disease knowledge |
| `resources/` | Resource observations and device capabilities |
| `workflow/` | Plan, task identity and turn state |

## Rules

- Types are immutable. Constructors throw `ArgumentError` on invalid values.
- JSON is used only where data leaves the running app. Decoders are strict: unknown fields, explicit `null`, unknown enum values and out-of-bound values throw `DecodeException` with the JSON path.
- Field names are `camelCase`; enum wire values are `snake_case`. Absent optional fields are omitted.
- A new payload type implements `TaskPayload` (and `HasClaims` if it makes claims) and is registered in a `PayloadDecoders`.
- Keep domain types independent of the Planner notation and the cloud wire format.

## Test

From this folder:

```powershell
dart test
```

Each JSON type has a golden file in `test/fixtures/`. A change to a contract needs matching encoder, decoder, fixture and test changes.
