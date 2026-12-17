/// Signals sampled together. Gateway observations come from request outcomes.
enum ResourceSignal { memory, power, thermal, connectivity, storage, gateway }

enum ThermalStatus {
  none,
  light,
  moderate,
  severe,
  critical,
  emergency,
  shutdown,
}

typedef MemoryState = ({
  int? availableBytes,
  int? thresholdBytes,
  bool? lowMemory,
  int? processRssBytes,
});

typedef PowerState = ({
  int? batteryPercent,
  bool? charging,
  bool? batterySaver,
});

typedef ConnectivityState = ({
  bool connected,
  int? networkId,
  bool? validated,
  bool? metered,
});

typedef GatewayState = ({
  bool reachable,
  int consecutiveFailures,
  Duration? roundTripTime,
  double? uploadBytesPerSecond,
  double? downloadBytesPerSecond,
});

/// A null value is an unavailable observation. A null timestamp means unsampled.
final class ResourceReading<T> {
  const ResourceReading(this.value, this.observedAt);

  final T? value;
  final Duration? observedAt;

  bool wasSampledWithin(Duration now, Duration maxAge) {
    final time = observedAt;
    return time != null && now >= time && now - time <= maxAge;
  }
}

/// Typed platform or gateway update. Null denotes an attempted, unknown reading.
final class ResourceSample {
  const ResourceSample.memory(MemoryState? memory)
    : this._(ResourceSignal.memory, memory);
  const ResourceSample.power(PowerState? power)
    : this._(ResourceSignal.power, power);
  const ResourceSample.thermal(ThermalStatus? thermal)
    : this._(ResourceSignal.thermal, thermal);
  const ResourceSample.connectivity(ConnectivityState? connectivity)
    : this._(ResourceSignal.connectivity, connectivity);
  const ResourceSample.storage(int? freeStorageBytes)
    : this._(ResourceSignal.storage, freeStorageBytes);
  const ResourceSample.gateway(GatewayState? gateway)
    : this._(ResourceSignal.gateway, gateway);

  const ResourceSample._(this.signal, this.value);

  factory ResourceSample.unknown(ResourceSignal signal) =>
      ResourceSample._(signal, null);

  final ResourceSignal signal;
  final Object? value;
}

/// Latest observation from each source, captured on one monotonic clock.
final class ResourceSnapshot {
  ResourceSnapshot({
    this.sequence = 0,
    this.networkGeneration = 0,
    Map<ResourceSignal, ResourceReading<Object>> readings = const {},
  }) : _readings = Map.unmodifiable(readings);

  final int sequence;

  /// Capture with a gateway request. Changes whenever the default route changes.
  final int networkGeneration;

  final Map<ResourceSignal, ResourceReading<Object>> _readings;

  ResourceReading<MemoryState> get memory => _typed(ResourceSignal.memory);
  ResourceReading<PowerState> get power => _typed(ResourceSignal.power);
  ResourceReading<ThermalStatus> get thermal => _typed(ResourceSignal.thermal);
  ResourceReading<ConnectivityState> get connectivity =>
      _typed(ResourceSignal.connectivity);
  ResourceReading<int> get freeStorageBytes => _typed(ResourceSignal.storage);
  ResourceReading<GatewayState> get gateway => _typed(ResourceSignal.gateway);

  ResourceReading<Object> reading(ResourceSignal signal) =>
      _readings[signal] ?? const ResourceReading(null, null);

  ResourceReading<T> _typed<T>(ResourceSignal signal) {
    final sample = reading(signal);
    return ResourceReading(sample.value as T?, sample.observedAt);
  }
}

final class ResourceChange {
  ResourceChange(
    this.snapshot,
    Set<ResourceSignal> signals, {
    this.urgent = false,
  }) : signals = Set.unmodifiable(signals);

  final ResourceSnapshot snapshot;
  final Set<ResourceSignal> signals;
  final bool urgent;
}

/// Read-only interface used by orchestration and the local model host.
abstract interface class ResourceMonitor {
  ResourceSnapshot get latest;
  Duration get now;
  Stream<ResourceChange> get changes;

  /// Refresh selected stale device observations. A zero age forces sampling.
  /// Gateway reachability comes from the Cloud Bridge and is never probed here.
  Future<ResourceSnapshot> refresh(
    Set<ResourceSignal> signals, {
    Duration maxAge = const Duration(seconds: 15),
  });
}
