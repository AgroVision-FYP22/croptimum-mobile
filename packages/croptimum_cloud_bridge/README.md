# Croptimum cloud bridge

The Cloud Bridge connects the mobile app to the authenticated `product-agrovision` gateway. It handles transport, authentication, and request mapping. Report authentication expiry, transport failures, and cancellation where supported as typed outcomes. The orchestration components handle turn ownership, placement, and workflow state.

## Cloud mode

Send the whole turn through the existing chat APIs. Map the final answer and any WebSocket progress back to the mobile app. If the link drops after submission, the turn stays cloud-owned. Refresh the transcript after reconnection and reconcile the outcome when the saved exchange is unambiguous. Reliable status lookup by client turn ID and safe resubmission would need separate backend support.

## Hybrid mode

Send one supported specialist operation with its permitted typed inputs and an attempt ID. Return the typed finding with its provenance, or report a confirmed failure or an unknown remote outcome. After an ambiguous disconnect, use the same request ID to recover the task status or result.

The phone keeps ownership of the workflow. The [Workflow Executor](../croptimum_orchestration/lib/src/workflow_executor/README.md) checks that the reply matches an eligible attempt and the current input versions before committing it. Report transfer sizes and timings to support placement estimates. Transcript synchronization remains a separate operation.

## Backend changes in `product-agrovision`

- **Gateway.** Add authenticated task submission and status or result lookup. Validate each operation against the supported set, check its inputs and caller access, and return a typed outcome.
- **Task records.** Persist the request and outcome so the phone can recover after disconnecting. Resubmitting the same request ID and inputs should return the existing status or result. Reject reuse of an ID with different inputs.
- **Operation adapters.** Execute the requested operation through an existing backend service or an internal single-worker adapter in `agentic-engine`. Return findings and evidence that meet the operation's contract. The existing chat API continues to handle whole-turn execution.

Test the mobile flows with fake transports first. A read-only Weather operation is a candidate for the first live integration. Check that the available forecast fields and provenance meet its needs, then test recovery when the backend finishes but the phone loses the reply. Decide the exact request and result contracts, status transitions, and implementation during development.
