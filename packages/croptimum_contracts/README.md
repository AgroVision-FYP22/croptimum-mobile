# Croptimum contracts

Start here for plain Dart values and messages shared across runtime packages. Contracts cover turn mode, operation descriptions, planning and validation messages, task execution and result messages, and workflow snapshots and progress. Cross-package ports such as `WorkflowStateStore` live here only when both the orchestrator and a package-owned adapter must depend on the same boundary. Concrete policies and implementations live with the package that owns their behavior. No storage, inference, worker, placement, or UI implementation belongs here.

The Resource Monitor contract defines immutable device and gateway snapshots, sample freshness, and material change notifications. The device runtime implements the monitor, and Android APIs remain behind the app's platform adapter.

The monitor's `ResourceSnapshot` is distinct from `PlacementResourceSnapshot`, the compact placement-policy input. An app/runtime adapter can translate fresh monitor readings into placement observations without creating an ambiguous export or coupling the policy to platform signal details.

The local SLM contract defines the role, scoped prompt inputs, output budget, optional format constraint, timeout, and cancellation signal. Responses carry output or a typed failure and available measurements. The Local SLM Host provides the implementation, with model and native runtime details behind its adapter.

| Add under `lib/src/` | Shared concepts |
|---|---|
| `execution/` | Mode, ownership, execution site, limits and cancellation |
| `workflow/` | Plan, task identity, turn state and Judge verdict |
| `tasks/` | Typed requests and results, references, correlation and failure |
| `agents/` | Operation signatures and capability declarations |
| `planning/` | Planner proposals, validated plans and validation outcomes |
| `evidence/` | Source identifiers, versions, freshness and uncertainty |
| `resources/` | Resource observations and device capabilities |

The Registry creates a mode-filtered `OperationCatalog` bound to a turn and catalog version. The Planner and Validator use the same catalog snapshot. It lists logical operations, while `ImplementationDescriptor` records concrete implementations. Placement rechecks live availability and resources before dispatch. A valid plan is for a mobile-coordinated Mobile or Hybrid turn; Cloud-owned turns go through the cloud coordinator.

`ModeResolutionRequest` carries an explicit preference, request profile, permissions and timestamped `ModeCapabilities` snapshot. The Mode Resolver returns a `ResolvedTurn`, consent-required alternatives, or infeasibility reasons. A resolved mode fixes coordinator ownership and allowed sites; both Hybrid delegation and Cloud ownership require explicit cloud authorization. The capability snapshot is only preflight evidence and does not replace live Registry checks during per-task placement.

`WorkflowSnapshot` identifies the revision of each active task result separately from the current workflow revision. This preserves original attempt provenance when an unchanged result is carried forward. The Blackboard adapter owns atomic start/revision/claim/commit/failure/completion operations; orchestration supplies policy and validated state-transition requests.

## Ports for the end of a turn and for agents

`TaskRunner` (runs one attempt of a task), `WorkflowFinalizer` (turns the settled workflow into a checked answer), `FinalizationProposal` (its `PASS`, `REVISE` or `ABSTAIN` result) and `SettledGap` live here so agent packages can implement them without importing orchestration. See [ADR 0004](../../docs/decisions/0004-workflow-ports-in-contracts.md). `WorkflowEventSource` lets screens follow a turn: `watch` replays what happened after a (revision, sequence) position and then streams new events, published only after they are stored.

## Weather values and shared helpers

`GeoLocation`, `WeatherForecast` and `WeatherObservation` are the values of the weather operation, with the value types `Location`, `Date` and `Forecast`. Numbers are whole tenths (`125` is 12.5 mm) so that they compare and hash exactly, and a missing value is null, never zero. `canonicalDigest` hashes a value in one fixed form for a result's `outputDigest`; it accepts integers and text, not fractions. `FreshnessPolicy` is the single rule for how fresh evidence is: current, dated, expired or unknown, and whether it may support advice to act. It takes the current time as an argument and never reads a clock.

## Task requests and results

Each registered operation declares its input and result types. Workers receive only the typed inputs their operation declares and return a correlated typed result for the runtime to validate. Correlation includes the turn revision, task invocation, attempt, operation, implementation, site, contract version, policy version, and input digest. Results also carry consumed input versions and evidence references so stale or duplicate replies can be rejected.

Keep structured domain types independent of compact Planner notation and cloud wire formats. Test serializers with valid data, unknown versions, missing values and invalid references. The Chat Repository owns the UI-facing conversation and session API. The Blackboard owns versioned workflow state. Neither owns planning or scheduling policy. Result messages keep evidence provenance and consumed versions; resource messages contain observations and cost estimates, not cache handles. The Executor owns admission, while the Local SLM Host and KV controller apply inference/cache actions.
