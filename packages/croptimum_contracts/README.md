# Croptimum contracts

Start here for types that cross package boundaries. This package currently defines `ExecutionMode`, `JudgeDecision`, `Decimal`, the typed IDs, `Instant`, and the `Clock` and `IdSource` interfaces. It is plain Dart. Tests can import `package:croptimum_contracts/testing.dart` for `FakeClock` and `FakeIdSource`.

`TaskRequest` and `TaskResult` are the messages between the workflow and a worker. A result is `TaskOk`, `TaskPartial` (with at least one `Gap`), `TaskFailed` or `TaskCancelled`. Typed values are decoded through a `PayloadRegistry`; register a codec there for each new result type. A retry is built with `TaskRequest.nextAttempt`, which keeps the deadline.

`Correlation` identifies one attempt of one task. Use `checkReply` before committing a result: only the latest attempt is accepted, unless the caller lists an earlier one as still eligible during a fallback.

Decode with `JsonReader` and hash with `canonicalSha256`. The reader rejects unknown fields unless `ignoreUnknown` is set for data from another system. Both the reader and the hash reject text that is not in Unicode NFC, so code that takes in text (user input, knowledge-pack build, cloud bridge) must call `toNfc` first. None of those is written yet.

`EvidenceReference` points to the source behind a fact. It stores no freshness value: call `FreshnessPolicy.assess` with the current time. Examples are in [contract-fixtures](../../contract-fixtures/README.md).

`Decimal` holds measured values exactly. Use `Decimal.parse` for contract data and `Decimal.fromNum` with a chosen precision for numbers from outside JSON sources.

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
