# Croptimum contracts

Start here for types that cross package boundaries. This package currently defines `ExecutionMode` and `JudgeDecision`. It is plain Dart.

| Add under `lib/src/` | Shared concepts |
|---|---|
| `execution/` | Mode, ownership, execution site, limits and cancellation |
| `workflow/` | Plan, task identity, turn state and Judge verdict |
| `tasks/` | Typed requests and results, references, correlation and failure |
| `agents/` | Operation signatures and capability declarations |
| `evidence/` | Source identifiers, versions, freshness and uncertainty |
| `resources/` | Resource observations and device capabilities |

Keep structured domain types independent of the compact Planner notation and the cloud wire format. Add an interface here when packages need a shared boundary. Decide fields and compatibility rules with their consumers. Test serializers with valid data, unknown versions, missing values and invalid references.
