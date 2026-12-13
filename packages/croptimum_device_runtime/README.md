# Croptimum device runtime

Expose observable memory pressure, available resources, battery, thermal state, network quality and platform capability where available. Represent unknown observations explicitly and include when each signal was collected. Prefer platform events and measured samples at relevant boundaries to frequent background polling.

Wrap platform APIs in adapters under `lib/src/` and present a testable observation stream. The monitor reports conditions. Placement and cache policy may interpret the same observations independently. Test unsupported platform signals, pressure events and changes in connectivity.

For [mode resolution and placement](../croptimum_orchestration/lib/src/placement/README.md), prefer Android events for battery, charging, thermal state and connectivity. Sample memory at decisions and before large local allocations. Maintain timestamped gateway reachability and measured link latency, failures, metering and throughput separately from network interface presence. Use real transfers and small permitted probes during active use where needed. A recovering link needs sustained success before it can be admitted again. Coalesce noisy events, while surfacing link loss and memory pressure promptly. Strict Mobile execution does not initiate gateway probes.
