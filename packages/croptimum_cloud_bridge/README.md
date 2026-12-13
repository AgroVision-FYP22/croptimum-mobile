# Croptimum cloud bridge

Provide the mobile client path to the cloud. A cloud-owned turn uses the server's whole-turn chat interface. A phone-owned Hybrid turn delegates a supported specialist task and receives its result while the mobile orchestrator retains ownership. A supported task endpoint and status semantics must be agreed with the backend before enabling delegation.

Place transport, authentication, request mapping and delegation under `lib/src/` when the boundary is ready. Handle authentication expiry, cancellation, retry ambiguity, missing progress and duplicate results through typed outcomes. Validate correlation, schema and provenance before accepting a reply. Treat transcript synchronization as distinct from delegated task execution. Use recorded frames and fake transports to test failure behavior.

For Hybrid, report attempt correlation, transfer sizes, measured timings and a typed distinction between a confirmed failure and an unknown remote outcome. The [Workflow Executor](../croptimum_orchestration/lib/src/workflow_executor/README.md) uses these observations to reconsider placement and accept at most one result. Use gateway health and server timing when available to support resource profiles.

A disconnected whole-turn request remains cloud-owned. The current gateway provides transcript retrieval after reconnection. Use it to reconcile an unambiguous outcome. A status lookup by client turn ID and an idempotent resubmission contract require backend support. A separate Mobile turn can be offered when appropriate.
