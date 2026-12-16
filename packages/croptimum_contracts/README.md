# Croptimum contracts

Start here for plain Dart types that cross package boundaries. The public library exposes execution modes, Judge decisions and offline pest requests, results and evidence.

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
