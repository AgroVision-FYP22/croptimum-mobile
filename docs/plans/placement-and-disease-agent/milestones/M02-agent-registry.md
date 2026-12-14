# M02. Agent Registry

**Package:** `croptimum_agent_runtime` · **Depends on:** M01

## Goal

A deterministic registry of worker implementations, indexed by operation, that the Executor and Placement Policy use to find compatible implementations. No language model anywhere.

## Read first

- [agent runtime README](../../../../packages/croptimum_agent_runtime/README.md)
- [runtime.md](../../../contracts/runtime.md) section 4
- README conflict C4 (what is and isn't in a registration)

## Files

Under `packages/croptimum_agent_runtime/lib/src/registry/`:

| File | Contents |
|---|---|
| `agent_registry.dart` | `AgentRegistry` |
| `registered_implementation.dart` | `RegisteredImplementation { AgentCapabilities capabilities; AgentWorker worker; Availability availability; }` |
| `operation_signature.dart` | `OperationSignature { op, ports, requiredPorts, payloadType }` |
| `registry_exception.dart` | `RegistryException` with `RegistryErrorCode` (`duplicate_impl`, `signature_mismatch`, `sealed`, `unknown_impl`, `invalid_capabilities`) |

Add a dependency on `croptimum_contracts` in `pubspec.yaml`.

## Behaviour

```dart
final class AgentRegistry {
  AgentRegistry({required Clock clock});

  /// Adds an implementation. Throws RegistryException.
  void register(AgentWorker worker, {bool initiallyReady = true, String? reason});

  /// After this, register() throws `sealed`. Called once bootstrap finishes.
  void seal();

  /// Compatible, ready implementations for [op] on [allowedSites], in stable order:
  /// local before cloud, then implId ascending.
  List<RegisteredImplementation> match(String op, {required Set<ExecutionSite> allowedSites});

  /// Same, including not-ready implementations, for placement explanations.
  List<RegisteredImplementation> candidates(String op);

  /// Updates readiness; increments the global generation if anything changed.
  void setAvailability(String implId, {required bool ready, String? reason});

  /// Monotonic counter, starts at 0. Placement rechecks it before dispatch.
  int get generation;

  /// What the Planner may see: operations and port types only, sorted by op.
  List<OperationSignature> operationCatalog();

  RegisteredImplementation implementation(String implId); // throws unknown_impl
}
```

Rules:

- `register` rejects: an `implId` already registered (`duplicate_impl`); capabilities with `contractVersion != 1`, or `requiredPorts` not a subset of `ports` (`invalid_capabilities`); a second implementation of the same `op` whose `ports`, `requiredPorts` or `payloadType` differ from the first (`signature_mismatch`). Different sites, lanes and models for the same op are allowed.
- `match` and `candidates` return unmodifiable lists; an unknown op returns an empty list.
- `operationCatalog` never exposes implementation IDs, sites or models.
- Registration records hold no measured costs or quality values (C4).
- Single-isolate use; no locking. Document this in the class comment.

## Tests

- Register and match one local implementation.
- Same op registered as local and cloud: `match` with `{local}` returns one; with both returns local first.
- Ordering: two local implementations return in `implId` order regardless of registration order.
- Duplicate `implId`; signature mismatch (ports, required ports, payload type each); invalid capabilities; register after `seal`.
- `setAvailability`: not-ready implementation excluded from `match` but present in `candidates`; generation increments only on a real change; unknown implId throws.
- `operationCatalog` contents and sorting.

Use a `FakeWorker` in `test/fakes/` that takes capabilities in its constructor.

## Acceptance criteria

- No language model, no I/O.
- Package README updated: what the Registry does now; Tool Host still planned.

## Reviewer notes

- Determinism: same registrations in any order produce the same `match` order and catalog.
- No placement logic here: the Registry filters, Placement ranks.

## Commits

- `feat(agent_runtime): add capability-based agent registry`
- `docs(agent_runtime): describe the implemented registry`

## Notes from implementation (14 December 2026)

Settled with the plan owner, for points the spec left open:

- **Catalog:** `operationCatalog` lists every registered operation, whether or not an implementation is ready.
- **Generation:** `register` does not increment it. Each `Availability.generation` is the registry generation when the entry was registered or last changed, so one registered after a change starts above 0.
- **A change:** a different `ready` or `reason`. Otherwise `setAvailability` keeps the entry, including `observedAt`.

Implementation choices:

- **Refusals:** `register` checks `sealed`, `invalid_capabilities`, `duplicate_impl`, then `signature_mismatch`, and changes nothing when it refuses. An empty `reason` throws `ArgumentError`.
- **Snapshots:** capabilities are read from the worker once, at registration. A returned entry does not change when availability does.

## Review fixes (14 December 2026)

- **Catalog:** `ports` and `requiredPorts` are sorted by port name. Before, they kept the order of whichever implementation registered first.
- **Tests:** added cases for an empty `reason` in `setAvailability`, the refusal order, registration after an availability change, and an empty `allowedSites`.
