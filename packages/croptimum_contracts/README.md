# Croptimum contracts

Start here for types that cross package boundaries. It is plain Dart with no dependencies beyond the SDK.

The Resource Monitor contract, under `lib/src/device/`, defines immutable device and gateway snapshots, sample freshness, and material change notifications. The device runtime implements the monitor, and Android APIs remain behind the app's platform adapter.

The local SLM contract, under `lib/src/inference/`, defines the role, scoped prompt inputs, output budget, optional format constraint, timeout, and cancellation signal. Responses carry output or a typed failure and available measurements. The Local SLM Host provides the implementation, with model and native runtime details behind its adapter.

The contracts form two layers that meet at the Executor's `TaskRunner` port:

- **Worker wire layer** (from the placement and disease work, ADR 0003): `Correlation`, `TaskRequest`, `TaskResult`, `TaskInput`, `TaskPayload`, `TaskError`, `EvidenceReference`, `ExecutionSite`, `ModePreference`, `AgentWorker`. Strict JSON codecs; only a reply read with `fromCloud` ignores unknown fields. This is the boundary workers and the cloud bridge use.
- **Workflow layer** (Executor, Dependency Engine, Blackboard): `TaskInvocation`, `TaskOutcome`, `TaskCorrelation`, `ConsumedInputVersion`, `TaskState`, `WorkflowSnapshot`, `TaskRecordSnapshot`, `PlanValidationIssue`, `TaskPlacementDecision` and the planning and mode-resolution messages. Plain in-process values; versions and digests are owned by the Executor.

Where both layers needed the same name, the wire layer keeps it and the workflow type has a distinct name (ADR 0004). `ExecutionSite`, `ModePreference` and `EvidenceReference` are shared, single definitions.

The monitor's `ResourceSnapshot` is distinct from `PlacementSnapshot` (the Mode Resolver and placement input) and from `PlacementResourceSnapshot`, the compact input of the per-task placement baseline. An adapter translates fresh monitor readings into placement observations without coupling policy to platform signals.


## Implemented

| Folder under `lib/src/` | Types |
|---|---|
| `json/` | `JsonReader`, `JsonWrite`, `DecodeException` |
| `execution/` | `ExecutionMode`, `ModePreference`, `ExecutionSite`, `UserExecutionSettings`, `SharingPolicy`, `ModeDecision`, `Clock`, `SystemClock`, `Deadline`, `CancellationSource`, `CancellationToken` |
| `resources/` | `PlacementSnapshot` (the placement and mode-resolver input), `ThermalLevel`, `LinkState` |
| `device/` | `ResourceMonitor`, `ResourceSnapshot`, `ResourceReading`, `ResourceSample`, `ResourceChange`, `ResourceSignal`, `ThermalStatus` |
| `inference/` | `SlmInference`, `SlmRequest`, `SlmExample`, `SlmResult`, `SlmRole`, `SlmMetrics`, `SlmCancellation` |
| `workflow/` | `JudgeDecision` |
| `domain/` | `Crop` |
| `domain/disease/` | `DiseasePayload`, `GuidancePayload`, `Candidate`, `DiseaseGate`, `NeedsInput`, `GuidanceSection`, `LookupAspect`, `diseasePayloadDecoders` |
| `tasks/` | Pest Agent types in `pest.dart` (`PestResult`, `PestCandidate`, `PestEvidence` and others), `Correlation`, `TaskInput` (`TextInput`, `ArtifactInput`, `PayloadInput`), `ArtifactRef`, `TaskRequest`, `TaskResult`, `TaskStatus`, `TaskError`, `TaskErrorCode`, `TaskPayload`, `PayloadDecoders` |
| `evidence/` | `Finding` and `FindingValue` (what a cloud worker found, ADR 0021), `EvidenceReference`, `EvidenceKind`, `Freshness`, `Claim`, `HasClaims` |
| `agents/` | `AgentWorker`, `AgentCapabilities`, `ExecutionLane`, `Availability`, `ValidationResult`, `ValidationIssue`, `ExecutionContext` |
| `ports/` | `LeafImageAnalyzer`, `DiseaseKnowledge` and their value types, `PortException`, `PortErrorCode` |
| `workflow/` (workflow layer) | `WorkflowSnapshot`, `TaskRecordSnapshot`, state-store requests and responses, `WorkflowEvent`, `JudgeDecision` |
| `tasks/` (workflow layer) | `TaskInvocation`, `TaskOutcome`, `TaskCorrelation`, `ConsumedInputVersion`, `TaskFailure`, `TaskState`, `TaskPlacementDecision` |
| `planning/` | `PlannerTopic`, `TopicOperation`, `PlanProposal`, `ValidatedPlan`, `PlanValidationIssue` |
| `agents/` (workflow layer) | `OperationSpec`, `PlannerLabel`, `OperationCatalog`, `ValueType` |
| `execution/` (workflow layer) | `ResolvedTurn`, `ModeResolutionResult` (`ModeResolved`, `ModeNeedsConsent`, `ModeInfeasible`), `ExecutionPermissions`, `TurnCoordinator` |

The Registry creates a mode-filtered `OperationCatalog` bound to a turn and catalog version. The Planner and Validator use the same catalog snapshot. It lists logical operations, while `ImplementationDescriptor` records concrete implementations. Placement rechecks live availability and resources before dispatch. A valid plan is for a mobile-coordinated Mobile or Hybrid turn; Cloud-owned turns go through the cloud coordinator.

The Execution Mode Resolver (`ExecutionModeResolver`, in `croptimum_orchestration`) returns a `ModeDecision`. `ResolvedTurnBuilder` turns it into a `ModeResolutionResult`: a `ResolvedTurn`, a `ModeNeedsConsent` when the user must agree first, or a `ModeInfeasible` with reason codes. A `ResolvedTurn` fixes coordinator ownership, the allowed sites and the data permissions for the turn. Both Hybrid delegation and Cloud ownership require cloud delegation permission. The resolver's snapshot is preflight evidence and does not replace live Registry checks during per-task placement.

`TaskRecordSnapshot.retryAt` (implemented) is the earliest time a retryable failed task may be claimed again. The Executor chooses it (`RecordTaskFailureRequest.retryAt`) and the Blackboard persists it and refuses to re-claim before it; `claimTaskAttempt` clears it. `ConsumedInputVersion` validates `key`, `version` and `digest` with `ArgumentError` in all build modes, so it no longer has a `const` constructor.

`WorkflowSnapshot` identifies the revision of each active task result separately from the current workflow revision. This preserves original attempt provenance when an unchanged result is carried forward. The Blackboard adapter owns atomic start/revision/claim/commit/failure/completion operations; orchestration supplies policy and validated state-transition requests.

## Ports for the end of a turn and for agents

`TaskRunner` (runs one attempt of a task), `WorkflowFinalizer` (turns the settled workflow into a checked answer), `FinalizationProposal` (its `PASS`, `REVISE` or `ABSTAIN` result) and `SettledGap` live here so agent packages can implement them without importing orchestration. See [ADR 0006](../../docs/decisions/0006-workflow-ports-in-contracts.md). `WorkflowEventSource.watch` replays events after a revision and sequence position, then streams newly stored events.

The Blackboard journal stores the optional workflow metadata on `EvidenceReference`, including citation version, validity start and uncertainty. Worker wire JSON retains the existing provenance fields and evidence decoder.

## Weather values and shared helpers

`GeoLocation`, `WeatherForecast` and `WeatherObservation` are the values of the weather operation, with the value types `Location`, `Date` and `Forecast`. Numbers are whole tenths (`125` is 12.5 mm) so that they compare and hash exactly, and a missing value is null, never zero. `canonicalDigest` hashes a value in one fixed form for a result's `outputDigest`; it accepts integers and text, not fractions. `FreshnessPolicy` is the single rule for how fresh evidence is: current, dated, expired or unknown, and whether it may support advice to act. It takes the current time as an argument and never reads a clock.

## Workflow-layer task invocations and outcomes

Each registered operation declares its input and result types. Workers receive only the typed inputs their operation declares and return a correlated typed result for the runtime to validate. Correlation includes the turn revision, task invocation, attempt, operation, implementation, site, contract version, policy version, and input digest. Results also carry consumed input versions and evidence references so stale or duplicate replies can be rejected.

Keep structured domain types independent of compact Planner notation and cloud wire formats. Test serializers with valid data, unknown versions, missing values and invalid references. The Chat Repository owns the UI-facing conversation and session API. The Blackboard owns versioned workflow state. Neither owns planning or scheduling policy. Result messages keep evidence provenance and consumed versions; resource messages contain observations and cost estimates, not cache handles. The Executor owns admission, while the Local SLM Host and KV controller apply inference/cache actions.

The fields follow decision D7 of the [implementation plan](../../docs/plans/placement-and-disease-agent/README.md#2-settled-decisions): contracts start minimal, with only what the components being built now need. Input digests and read versions from the [runtime contracts](../../docs/contracts/runtime.md) are added when the Workflow Executor needs them.

Products and doses are carried only by `Treatment` rows, copied word for word; guidance has no chemical control section. A candidate or label score is a ranking value, not a probability, unless a `calibrationId` comes with it. The two ports have no implementation yet: `croptimum_local_ai` will implement `LeafImageAnalyzer` and `croptimum_knowledge` will implement `DiseaseKnowledge`. Port value types never leave the running app, so they have no JSON form.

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
