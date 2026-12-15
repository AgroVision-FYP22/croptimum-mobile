# ADR 0002 • Adaptive loading and retention of role KV checkpoints

**Agreed design · Android implementation and validation pending**

## Decision

Use one shared local SLM across roles. Keep its loaded weights resident while a turn is active or the chat is open. Let the KV Cache Controller independently manage checkpoints for the fixed, user-free prefixes of roles that actually call the local model.

Precompute each supported role prefix once per compatible configuration and keep its checkpoint on disk. Load a checkpoint when its role executes and the controller selects restore. Reuse an already resident copy when compatible. After a call, keep the static state in RAM only when the available budget and likely reuse justify it. The controller can retain several inactive role checkpoints or release them all under pressure. Keep one active generation.

The Resource Monitor provides observations, the executor owns admission and reservations, and the Local SLM Host applies cache actions at safe native boundaries. Use the current graph and recent role usage to estimate which local role may need its prefix next. Exact-prefix verification applies on every reuse.

## Trade-offs and evaluation

| Policy | What it trades |
|---|---|
| Always restore on demand | Releases inactive role state after each call. Repeated roles can pay repeated restore costs. |
| Keep all role checkpoints resident | Avoids recurring restore costs on supported devices. Inactive roles occupy capacity between calls. |
| Adaptive loading and retention | Keeps useful resident state within the current budget and loads other checkpoints on demand. Adds a small decision cost. |
| Full prefill | Avoids persistent checkpoint storage and restore staging. Recomputes the fixed prefix for each call. |

Use the same model residency rule in all four arms. Measure physical app memory, logical KV slots, latency, energy, output validity, and controller overhead. Collect infeasible configurations as results. Use the [resource policy](../architecture/policies.md#kv-cache-controller) for the implementation and the [evaluation protocol](../research/evaluation.md#primary-cache-comparison) for the experiment.

The primary study concerns resource- and demand-aware loading and retention. Corrections may change which roles execute. Predicting how much of a user-specific prefix survives an edit can be evaluated separately. This decision refines the cache policy in [ADR 0001](0001-mobile-execution.md) while keeping a single heavy inference slot.
