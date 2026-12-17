# Croptimum device runtime

The Resource Monitor shares timestamped device and network observations. The Dart package owns snapshot state, coalescing, and passive gateway measurements. The Android app supplies a platform-channel adapter and creates one monitor at its composition root.

## Signals and sampling

| Signal | How and when to observe it |
|---|---|
| Memory pressure and available memory | Listen for supported running-memory pressure events. Android UI-hidden and background trim callbacks describe the app lifecycle. Use actual memory readings on foreground return and before heavy local work, especially model loads and KV restores. The Workflow Executor accounts for outstanding allocations and reservations. |
| Thermal state | Use thermal status readings and events where Android exposes them. Admission policies decide when recovery is sufficient to restore capacity. |
| Battery, charging, and Battery Saver | Update the snapshot from OS events. Notify when charging or Battery Saver changes, or battery level crosses a boundary used by policy. |
| Connectivity and gateway quality | Track Android connectivity and metering separately from gateway reachability. Use real requests to update gateway latency, failures, and transfer estimates for the active network. |

Gateway reachability stays unknown until the Cloud Bridge reports an authorized request outcome. Capture the snapshot's network generation before dispatch and pass it with the outcome to the monitor. An observed route change clears measurements from the previous route. When Android first confirms a new route is metered, the monitor sends an urgent change, including when metering was unknown in the handoff event. Report transport reachability separately from task success. Any future gateway probe belongs to the Cloud Bridge with its existing permission checks.

## Notifications and decisions

Keep one shared snapshot in memory. Consumers read it before making a decision and refresh only the readings they need when those readings are stale. The monitor updates the snapshot before notifying subscribers. On notification, subscribers read the latest snapshot before acting.

| Consumer | When it reads | When it subscribes |
|---|---|---|
| [Mode Resolver](../croptimum_orchestration/lib/src/placement/README.md) | Before planning each new turn, to choose Mobile, Hybrid, or Cloud. | Uses an on-demand read at turn start. |
| [Workflow Executor](../croptimum_orchestration/lib/src/workflow_executor/README.md) | Before admitting expensive work, alongside its outstanding reservations. | During an active turn, for changes that can affect admission or placement, such as link loss, metering, or memory pressure. |
| [KV Cache Controller](../croptimum_local_ai/README.md) | Before loading, restoring, or retaining a checkpoint, to check available resources. | While it holds cache state, for relevant memory and thermal changes, including between inference calls. |

**Example.** The Mode Resolver reads the snapshot and chooses Hybrid. While a remote specialist runs, Android reports memory pressure. The monitor records it and alerts the KV Cache Controller and Workflow Executor. The controller can release an idle checkpoint. The executor checks memory before starting the next local task. The turn continues in Hybrid mode.

## Keep monitoring overhead low

The app samples once at launch and on foreground return. Reads of the latest snapshot do no platform work. Targeted refreshes merge concurrent requests, reuse recent readings, and time out if the platform is unresponsive. A failed refresh preserves the last observed value and its timestamp and allows a retry on the next requested refresh. Unavailable connectivity observations follow the same rule. A newer event can supersede an in-flight sample. An event with only a pressure flag or a network handover triggers an on-demand refresh of the missing details at the next decision.

Use Android callbacks and existing Cloud Bridge request measurements. Batch routine notifications and deliver pressure, link loss, and severe thermal events as they arrive. There is no recurring polling loop. Keep high-frequency profiling in the evaluation tools. On newer Android versions, system memory samples before heavy work are especially important because legacy pressure callbacks are limited.

## Integration points

- Read `ResourceMonitor.latest` for a snapshot or call `refresh` with only the signals needed for a decision. Each observation has a monotonic timestamp. A successful sample can report an unknown value for an unavailable signal. An unavailable connectivity observation preserves the last observed route.
- Subscribe to `changes` during relevant work and inspect the changed signals. Recheck the current snapshot before acting and dispose the subscription when finished.
- The Cloud Bridge can feed measured outcomes to `DeviceResourceMonitor.recordGatewayRequest`. It can supply round-trip time and measured directional rates when available. Connection recovery and retry limits remain policy decisions.

The 15 s freshness window, 200 ms notification batching, and 2 s sample timeout are pilot defaults. Battery boundary notifications default to 20% and 25%. Verify idle overhead and reaction time on physical Android hardware before tuning them. The monitor exposes process RSS where Android supports it. App-wide memory budgets, high-rate PSS profiling, and native allocation reservations are separate measurements.
