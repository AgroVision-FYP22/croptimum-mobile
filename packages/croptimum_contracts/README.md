# Croptimum contracts

Start here for types that cross package boundaries. It is plain Dart with no dependencies beyond the SDK.

The Resource Monitor contract, under `lib/src/device/`, defines immutable device and gateway snapshots, sample freshness, and material change notifications. The device runtime implements the monitor, and Android APIs remain behind the app's platform adapter.

The local SLM contract, under `lib/src/inference/`, defines the role, scoped prompt inputs, output budget, optional format constraint, timeout, and cancellation signal. Responses carry output or a typed failure and available measurements. The Local SLM Host provides the implementation, with model and native runtime details behind its adapter.

## Implemented

| Folder under `lib/src/` | Types |
|---|---|
| `json/` | `JsonReader`, `JsonWrite`, `DecodeException` |
| `execution/` | `ExecutionMode`, `ModePreference`, `ExecutionSite`, `UserExecutionSettings`, `SharingPolicy`, `ModeDecision`, `Clock`, `SystemClock`, `Deadline`, `CancellationSource`, `CancellationToken` |
| `resources/` | `PlacementSnapshot` (the placement and mode-resolver input), `ThermalLevel`, `LinkState` |
| `device/` | `ResourceMonitor`, `ResourceSnapshot`, `ResourceReading`, `ResourceSample`, `ResourceChange`, `ResourceSignal`, `ThermalStatus` |
| `inference/` | `SlmInference`, `SlmRequest`, `SlmResult`, `SlmRole`, `SlmMetrics`, `SlmCancellation` |
| `workflow/` | `JudgeDecision` |
| `domain/` | `Crop` |
| `domain/disease/` | `DiseasePayload`, `GuidancePayload`, `Candidate`, `DiseaseGate`, `NeedsInput`, `GuidanceSection`, `LookupAspect`, `diseasePayloadDecoders` |
| `tasks/` | Pest Agent types in `pest.dart` (`PestResult`, `PestCandidate`, `PestEvidence` and others), `Correlation`, `TaskInput` (`TextInput`, `ArtifactInput`, `PayloadInput`), `ArtifactRef`, `TaskRequest`, `TaskResult`, `TaskStatus`, `TaskError`, `TaskErrorCode`, `TaskPayload`, `PayloadDecoders` |
| `evidence/` | `EvidenceReference`, `EvidenceKind`, `Freshness`, `Claim`, `HasClaims` |
| `agents/` | `AgentWorker`, `AgentCapabilities`, `ExecutionLane`, `Availability`, `ValidationResult`, `ValidationIssue`, `ExecutionContext` |
| `ports/` | `LeafImageAnalyzer`, `DiseaseKnowledge` and their value types, `PortException`, `PortErrorCode` |

The fields follow decision D7 of the [implementation plan](../../docs/plans/placement-and-disease-agent/README.md#2-settled-decisions): contracts start minimal, with only what the components being built now need. Input digests and read versions from the [runtime contracts](../../docs/contracts/runtime.md) are added when the Workflow Executor needs them.

The disease types carry no pesticide or dose information, and guidance has no chemical control section. A candidate or label score is a ranking value, not a probability, unless a `calibrationId` comes with it. The two ports have no implementation yet: `croptimum_local_ai` will implement `LeafImageAnalyzer` and `croptimum_knowledge` will implement `DiseaseKnowledge`. Port value types never leave the running app, so they have no JSON form.

The team has not yet reviewed these contracts.

## Planned

| Folder under `lib/src/` | Shared concepts |
|---|---|
| `domain/` | Payloads for the other specialist agents |
| `resources/` | Device capabilities |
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
