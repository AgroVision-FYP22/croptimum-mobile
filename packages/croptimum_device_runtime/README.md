# Croptimum device runtime

The Resource Monitor shares timestamped device and network observations. Use Android events, samples before expensive work, and measurements from existing cloud requests. Represent unknown and stale readings explicitly.

## Signals and sampling

| Signal | How and when to observe it |
|---|---|
| Memory pressure and available memory | Listen for supported pressure events. Refresh available memory before admitting heavy local work, especially model loads and KV restores. The runtime also accounts for its own allocations and reservations. |
| Thermal state | Use thermal status events. Require sustained recovery before the runtime restores capacity for heavy local work. |
| Battery, charging, and Battery Saver | Update the snapshot from OS events. Notify when charging or Battery Saver changes, or battery level crosses a boundary used by policy. |
| Connectivity and gateway quality | Track Android connectivity and metering separately from gateway reachability. Use real requests to update gateway latency, failures, and transfer estimates for the active network. |

Use a small permitted gateway probe during active use only when a pending Cloud or Hybrid decision needs fresher reachability, or a waiting task needs to detect recovery. Require sustained success before readmitting a recovering link. Strict Mobile mode stays offline.

## Notifications and decisions

Give the [Mode Resolver](../croptimum_orchestration/lib/src/placement/README.md) the latest snapshot before planning. Notify the Workflow Executor promptly of changes that can affect task admission, such as link loss, a switch to metered data, or memory pressure. Send relevant memory and thermal changes to the KV Cache Controller. Coalesce ordinary fluctuations and keep the snapshot current between notifications.

The monitor reports conditions. Placement and cache decisions stay with their respective policies. Calibrate sampling intervals, thresholds, and recovery timings on Android using idle energy, extra network traffic, dispatch overhead, and reaction time.
