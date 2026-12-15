# Croptimum agent runtime

Own shared worker integration, capability resolution and the Tool Host.

**Implemented:** the Agent Registry and the `DiagnosticSink` interface. **Planned:** the Tool Host.

`DiagnosticSink` (in `lib/src/diagnostics/`) is where workers report unexpected failures. A `DiagnosticEntry` names the component, an event code and the error's type, never its message, so it holds no user content. Workers receive a sink through their constructor and the app supplies the implementation.

## Agent Registry

`AgentRegistry` (in `lib/src/registry/`) holds the worker implementations registered at app startup, indexed by operation. It is deterministic code with no language model and no I/O, and it is meant for a single isolate.

| Member | What it does |
|---|---|
| `register`, `seal` | Add workers during bootstrap, then close registration. Refuses a duplicate `implId`, a contract version other than 1, a required port that is not declared, and a second implementation of an operation whose ports, required ports or payload type differ |
| `match` | Ready implementations of an operation on the allowed sites: local before cloud, then `implId` |
| `candidates` | The same without the site and readiness filters, so placement can explain a rejection |
| `setAvailability`, `generation` | Update readiness. The generation rises on each real change, so a stale read can be detected before dispatch |
| `operationCatalog` | What the Planner may see: each registered operation's ports, required ports and payload type, ready or not. Operations and ports are sorted by name, so registration order does not show |
| `implementation` | One entry by `implId` |

Refusals throw `RegistryException` with a `RegistryErrorCode`.

The registry only filters. It does not check a request's inputs (the worker's `validateRequest` does) and it does not rank or select: Placement evaluates the candidates against live conditions and picks one for the dispatcher. Each registration is the worker's `AgentCapabilities`: identity, operation, site, lane, required models and packs, ports, payload type and resource profile key. Live resource state and measured cost and quality profiles stay outside it.

Several sites may implement one operation when they satisfy the same result and evidence contract. For example, an offline forecast snapshot and a cloud service can both implement `weather.forecast`; placement excludes a snapshot whose validity does not meet the task. A historical climate summary is a separate operation because it answers a different question.

For [lookahead placement](../croptimum_orchestration/lib/src/placement/README.md), freshness requirements and the rules for which inputs can be shared or redacted are also needed. These are not part of a registration. A composite implementation, such as local image preparation followed by a cloud call, needs an explicit registration and must pass cloud sharing gates. Escalation and fallback may use only compatible implementations under the turn's permissions.

## Worker integration and tools (planned)

Give workers a bounded execution context with input references, deadline and cancellation. The Tool Host exposes typed functions with limits appropriate to the operation. Keep tool calls predictable and capture provenance at that boundary. Add worker and tool modules as their interfaces become concrete. Test unavailable capabilities, invalid inputs, timeout and tool failures using fake implementations.
