# Croptimum contracts

The Resource Monitor contract defines immutable device and gateway snapshots, sample freshness, and material change notifications. The device runtime implements the monitor, and Android APIs remain behind the app's platform adapter.

The local SLM contract defines the role, scoped prompt inputs, output budget, optional format constraint, timeout, and cancellation signal. Responses carry output or a typed failure and available measurements. The Local SLM Host provides the implementation, with model and native runtime details behind its adapter.

Start here for types that cross package boundaries. This package currently defines `ExecutionMode` and `JudgeDecision`. It is plain Dart.

| Add under `lib/src/` | Shared concepts |
|---|---|
| `execution/` | Mode, ownership, execution site, limits and cancellation |
| `workflow/` | Plan, task identity, turn state and Judge verdict |
| `tasks/` | Typed requests and results, references, correlation and failure |
| `agents/` | Operation signatures and capability declarations |
| `evidence/` | Source identifiers, versions, freshness and uncertainty |
| `resources/` | Resource observations and device capabilities |

## Task requests and results

Each registered operation declares its input and result types. Workers receive only the typed inputs their operation declares and return a typed result for the runtime to validate. Decide the request and result structure, fields, and compatibility rules with their consumers during development.

Keep structured domain types independent of the compact Planner notation and the cloud wire format. Add an interface here when packages need a shared boundary. Test serializers with valid data, unknown versions, missing values and invalid references.
