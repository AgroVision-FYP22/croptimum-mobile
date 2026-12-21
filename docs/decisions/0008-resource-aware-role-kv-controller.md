# ADR 0008: Resource-aware role KV controller

Status: proposed (implemented in Dart; native residency not yet implemented)

## Context

ADR 0002 and the research plan call for adaptive management of fixed, user-free
role-prefix state shared by the Planner, Synthesizer and Judge. The production
Android host loads one context with `n_seq_max = 1`. Multi-sequence calls exist
only in a debug probe, whose results were limited to an emulator and short
fixtures. `RoleKvPolicy` was a pure decision function with no host or monitor
connection.

## Decision

1. `croptimum_local_ai` gains `RoleKvController`, which decides the path
   (resident, restore, prefill, unavailable) at dispatch and which inactive
   states to release at safe boundaries. It performs no native work.
2. Native operations sit behind an optional `RoleResidencyBackend` interface
   that a `SlmBackend` may also implement. `SlmBackend` is unchanged, so
   existing adapters and fakes keep working. Capabilities (sequence count,
   copy support, disk restore, resizable context, `stateVerified`) are reported
   by the adapter. Residency is used only when `stateVerified` is true.
3. The controller receives the existing `ResourceMonitor` from the app
   composition root. It reads `latest`, refreshes only the memory signal when
   the reading is stale, and subscribes to memory changes. Notifications are
   coalesced and only mark the controller dirty. Eviction runs on the host
   worker when no job is active. Unknown or stale readings admit nothing
   unless `unknownAllowanceBytes` is configured.
4. Five arms share the host, prompt rendering and integrity checks:
   `fullPrefill`, `allResident`, `fixedOnDemand`, `fixedBudget`, `adaptive`.
   An arm that is infeasible on the runtime (for example all-resident on a
   single-sequence context) emits an `infeasible` event and runs the known-good
   path; it is never reported as a cache hit.
5. Logical slots, allocated arena and process memory are reported separately.
   A release is `logicalOnly` unless `contextResizable` is true. No RAM saving
   is claimed from slot counts.

## Consequences

- Typed resource failures reuse `SlmFailureReason.unavailable`. A dedicated
  reason would change a shared contract and every consumer; it is deferred.
- Thresholds, the recency estimate and the latency model are provisional and
  must be frozen on development workloads before any evaluation.
- Revision-conditioned retention (ADR 0002 extension) stays out of scope.
