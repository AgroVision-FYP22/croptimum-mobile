# ADR 0005 • The value codec port lives in the contracts package

**Proposed · 18 December 2026**

## Context

The durable Blackboard stores task results, and a result's value can be any object. It needs a codec for each value type. The `ValueCodec` interface and the codecs for weather values were declared inside `croptimum_blackboard`. The weather agent, and every agent that follows, must supply the codec for its own result type, but [AGENTS.md](../../AGENTS.md) and the package guides say the Blackboard imports only contracts, and an agent may not import the Blackboard. An agent therefore could not offer its codec without breaking a dependency rule.

## Decision

Move the `ValueCodec` interface to `croptimum_contracts`, as with the workflow ports in [ADR 0004](0004-workflow-ports-in-contracts.md). Move the `LocationValueCodec` and `ForecastValueCodec` to `croptimum_agents`, next to the weather code they describe. `ValueCodecs.standard()` keeps the text types (dates, crops, advice); the app passes every agent's codecs through its `extra` parameter.

## Alternatives considered

| Alternative | Outcome |
|---|---|
| Keep the interface and the weather codecs in the Blackboard | Rejected. Agents could not provide codecs, and the Blackboard would grow a codec for every new agent. |
| Keep copies of the weather codecs in the Blackboard as well | Rejected. Two production copies of one format drift apart. |
| Let agents import the Blackboard | Rejected. It breaks the dependency rule and invites cycles. |

## Consequences

- One production copy of each codec, owned by the agent whose value it stores.
- The Blackboard's own tests carry small test-only copies, because the Blackboard may not depend on agents.
- A new agent supplies its codec in its registration and needs no change in the Blackboard.
