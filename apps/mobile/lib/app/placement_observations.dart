import 'package:croptimum_contracts/croptimum_contracts.dart';

/// What the device and network look like when a task is placed. Observations
/// are facts only; the Placement Policy decides what to do with them.
class PlacementObservations {
  const PlacementObservations({
    required this.memoryObservedAt,
    required this.availableMemoryBytes,
    required this.thermalState,
    required this.networkObservedAt,
    required this.networkConnected,
    this.batteryFraction,
    this.isCharging,
    this.metered,
    this.uploadBytesPerSecond,
    this.downloadBytesPerSecond,
    this.roundTripTime,
  });

  final DateTime memoryObservedAt;
  final int availableMemoryBytes;
  final ThermalState thermalState;
  final double? batteryFraction;
  final bool? isCharging;
  final DateTime networkObservedAt;
  final bool networkConnected;
  final bool? metered;
  final int? uploadBytesPerSecond;
  final int? downloadBytesPerSecond;
  final Duration? roundTripTime;

  PlacementResourceSnapshot get resources => PlacementResourceSnapshot(
    observedAt: memoryObservedAt,
    availableMemoryBytes: availableMemoryBytes,
    thermalState: thermalState,
    batteryFraction: batteryFraction,
    isCharging: isCharging,
  );

  NetworkSnapshot get network => NetworkSnapshot(
    observedAt: networkObservedAt,
    connected: networkConnected,
    metered: metered,
    estimatedUpstreamBytesPerSecond: uploadBytesPerSecond,
    estimatedDownstreamBytesPerSecond: downloadBytesPerSecond,
    roundTripTime: roundTripTime,
  );
}

abstract interface class PlacementObservationSource {
  Future<PlacementObservations> read(DateTime now);
}

/// Fixed observations, for tests and for platforms with no monitor.
class FixedPlacementObservations implements PlacementObservationSource {
  const FixedPlacementObservations({
    this.availableMemoryBytes = 1024 * 1024 * 1024,
    this.thermalState = ThermalState.nominal,
    this.networkConnected = true,
    this.batteryFraction,
    this.isCharging,
    this.roundTripTime,
    this.uploadBytesPerSecond,
  });

  final int availableMemoryBytes;
  final ThermalState thermalState;
  final bool networkConnected;
  final double? batteryFraction;
  final bool? isCharging;
  final Duration? roundTripTime;
  final int? uploadBytesPerSecond;

  @override
  Future<PlacementObservations> read(DateTime now) async =>
      PlacementObservations(
        memoryObservedAt: now,
        availableMemoryBytes: availableMemoryBytes,
        thermalState: thermalState,
        networkObservedAt: now,
        networkConnected: networkConnected,
        batteryFraction: batteryFraction,
        isCharging: isCharging,
        roundTripTime: roundTripTime,
        uploadBytesPerSecond: uploadBytesPerSecond,
      );
}

/// Reads the device resource monitor. A signal that is missing or too old is
/// reported as unknown (no memory, unavailable thermal state), never as fine.
class ResourceMonitorObservations implements PlacementObservationSource {
  ResourceMonitorObservations(
    this.monitor, {
    this.memoryBudgetBytes = 2 * 1024 * 1024 * 1024,
    this.maxObservationAge = const Duration(seconds: 15),
  });

  final ResourceMonitor monitor;

  /// What the app allows itself in total. The memory offered to a task is the
  /// smaller of this budget's remainder and what the system has free.
  final int memoryBudgetBytes;
  final Duration maxObservationAge;

  static final _unknown = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Future<PlacementObservations> read(DateTime now) async {
    ResourceSnapshot snapshot;
    try {
      snapshot = await monitor.refresh(const {
        ResourceSignal.memory,
        ResourceSignal.power,
        ResourceSignal.thermal,
        ResourceSignal.connectivity,
      }, maxAge: Duration.zero);
    } on Exception {
      // The monitor could not sample: use what it last saw. Old readings are
      // dropped as stale below.
      snapshot = monitor.latest;
    }

    final memoryTime = _wallClock(snapshot.memory.observedAt, now);
    final memory = memoryTime == null ? null : snapshot.memory.value;
    final rss = memory?.processRssBytes;
    final budgetLeft = rss == null
        ? memoryBudgetBytes
        : (memoryBudgetBytes - rss).clamp(0, memoryBudgetBytes);
    final free = memory?.availableBytes;
    final available = free == null || memoryTime == null
        ? 0
        : free.clamp(0, budgetLeft);

    final thermalTime = _wallClock(snapshot.thermal.observedAt, now);
    final thermal = thermalTime == null
        ? ThermalState.unavailable
        : _thermal(snapshot.thermal.value);

    final power = _wallClock(snapshot.power.observedAt, now) == null
        ? null
        : snapshot.power.value;
    final percent = power?.batteryPercent;

    final connectivityTime = _wallClock(snapshot.connectivity.observedAt, now);
    final connectivity = connectivityTime == null
        ? null
        : snapshot.connectivity.value;
    final gateway = _wallClock(snapshot.gateway.observedAt, now) == null
        ? null
        : snapshot.gateway.value;
    final validated =
        connectivity?.connected == true && connectivity?.validated == true;

    return PlacementObservations(
      memoryObservedAt: memoryTime ?? _unknown,
      availableMemoryBytes: available,
      thermalState: thermal,
      batteryFraction: percent == null
          ? null
          : (percent / 100).clamp(0, 1).toDouble(),
      isCharging: power?.charging,
      networkObservedAt: connectivityTime ?? _unknown,
      networkConnected: validated && gateway?.reachable != false,
      metered: connectivity?.metered,
      uploadBytesPerSecond: gateway?.reachable == true
          ? gateway?.uploadBytesPerSecond?.round()
          : null,
      downloadBytesPerSecond: gateway?.reachable == true
          ? gateway?.downloadBytesPerSecond?.round()
          : null,
      roundTripTime: gateway?.reachable == true ? gateway?.roundTripTime : null,
    );
  }

  /// The wall-clock time of a reading taken at monitor time [observedAt], or
  /// null when it is missing, from the future or older than the limit.
  DateTime? _wallClock(Duration? observedAt, DateTime now) {
    if (observedAt == null) return null;
    final age = monitor.now - observedAt;
    if (age.isNegative || age > maxObservationAge) return null;
    return now.subtract(age);
  }

  ThermalState _thermal(ThermalStatus? status) => switch (status) {
    ThermalStatus.none => ThermalState.nominal,
    ThermalStatus.light => ThermalState.light,
    ThermalStatus.moderate => ThermalState.moderate,
    ThermalStatus.severe => ThermalState.severe,
    ThermalStatus.critical ||
    ThermalStatus.emergency ||
    ThermalStatus.shutdown => ThermalState.critical,
    null => ThermalState.unavailable,
  };
}
