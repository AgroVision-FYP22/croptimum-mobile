# Croptimum device runtime

The Resource Monitor shares timestamped device and network observations. Use Android events, samples before expensive work, and measurements from existing cloud requests. Represent unknown and stale readings explicitly.

## Signals and sampling

| Signal | How and when to observe it |
|---|---|
| Memory pressure and available memory | Listen for supported pressure events. Refresh stale memory readings before heavy local work, especially model loads and KV restores. The Workflow Executor accounts for outstanding allocations and reservations. |
| Thermal state | Use thermal status events. Require sustained recovery before the runtime restores capacity for heavy local work. |
| Battery, charging, and Battery Saver | Update the snapshot from OS events. Notify when charging or Battery Saver changes, or battery level crosses a boundary used by policy. |
| Connectivity and gateway quality | Track Android connectivity and metering separately from gateway reachability. Use real requests to update gateway latency, failures, and transfer estimates for the active network. |

Use a small permitted gateway probe during active use only when a pending Cloud or Hybrid decision needs fresher reachability, or a waiting task needs to detect recovery. Require sustained success before readmitting a recovering link. Strict Mobile mode stays offline.

## Notifications and decisions

Keep one shared snapshot in memory. Consumers read it before making a decision and refresh only the readings they need when those readings are stale. The monitor updates the snapshot before notifying subscribers. On notification, subscribers read the latest snapshot before acting.

| Consumer | When it reads | When it subscribes |
|---|---|---|
| [Mode Resolver](../croptimum_orchestration/lib/src/placement/README.md) | Before planning each new turn, to choose Mobile, Hybrid, or Cloud. | Uses an on-demand read at turn start. |
| [Workflow Executor](../croptimum_orchestration/lib/src/workflow_executor/README.md) | Before admitting expensive work, alongside its outstanding reservations. | During an active turn, for changes that can affect admission or placement, such as link loss, metering, or memory pressure. |
| [KV Cache Controller](../croptimum_local_ai/README.md) | Before loading, restoring, or retaining a checkpoint, to check available resources. | While it holds cache state, for relevant memory and thermal changes, including between inference calls. |

**Example.** The Mode Resolver reads the snapshot and chooses Hybrid. While a remote specialist runs, Android reports memory pressure. The monitor records it and alerts the KV Cache Controller and Workflow Executor. The controller can release an idle checkpoint. The executor checks memory before starting the next local task. The turn continues in Hybrid mode.

## Keep monitoring overhead low

Reuse Android callbacks and measurements from Cloud Bridge requests. Serve ordinary reads from the shared snapshot, coalesce requests to refresh the same signal, and notify only interested consumers of material changes. Deliver pressure and link-loss events promptly. Avoid continuous polling and suspend any routine sampling when the app is inactive. Keep high-frequency profiling in the evaluation tools.

The monitor reports conditions. Placement and cache decisions stay with their respective policies. Leave sampling intervals, freshness limits, notification thresholds, and recovery timing for Android measurement. Check idle energy, extra network traffic, dispatch overhead, and reaction time before tuning them.
