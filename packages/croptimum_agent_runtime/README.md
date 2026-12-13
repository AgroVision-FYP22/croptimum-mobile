# Croptimum agent runtime

Own shared worker integration, capability resolution and the Tool Host.

## Agent Registry

Register implementations at app startup and index them by operation. Each entry declares its supported operation, input and result types, execution site and prerequisites such as models, data packs or a cloud capability. The Planner sees the logical operations. The registry matches typed requests to compatible implementations using deterministic code. This follows the cloud's pattern of a central registry and allows several implementations of an operation on mobile and cloud.

Placement evaluates those candidates against live conditions and selects one for the dispatcher. For example, an offline forecast snapshot and a cloud service can both implement `weather.forecast` when they satisfy the same result and evidence contract. Placement excludes a snapshot whose validity does not meet the task. A historical climate summary is a separate operation because it answers a different question.

For [lookahead placement](../croptimum_orchestration/lib/src/placement/README.md), supply stable implementation identity, the required model or pack, execution lane and resource profile reference, applicable freshness requirements and which inputs can be shared or redacted. Keep live state and measured cost and quality profiles outside the registration record. A composite implementation, such as local image preparation followed by a cloud call, needs an explicit registration and must pass cloud sharing gates. Escalation and fallback may use only compatible implementations under the turn's permissions.

## Worker integration and tools

Give workers a bounded execution context with input references, deadline and cancellation. The Tool Host exposes typed functions with limits appropriate to the operation. Keep tool calls predictable and capture provenance at that boundary. Add worker, registry and tool modules as their interfaces become concrete. Test unavailable capabilities, invalid inputs, timeout and tool failures using fake implementations.
