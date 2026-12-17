enum ThermalState { nominal, light, moderate, severe, critical, unavailable }

class PlacementResourceSnapshot {
  PlacementResourceSnapshot({
    required this.observedAt,
    required this.availableMemoryBytes,
    required this.thermalState,
    this.batteryFraction,
    this.isCharging,
  }) {
    if (availableMemoryBytes < 0 ||
        (batteryFraction != null &&
            (batteryFraction! < 0 || batteryFraction! > 1))) {
      throw ArgumentError(
        'Resource measurements are outside their valid range.',
      );
    }
  }

  final DateTime observedAt;
  final int availableMemoryBytes;
  final ThermalState thermalState;
  final double? batteryFraction;
  final bool? isCharging;
}

class NetworkSnapshot {
  NetworkSnapshot({
    required this.observedAt,
    required this.connected,
    this.metered,
    this.estimatedUpstreamBytesPerSecond,
    this.estimatedDownstreamBytesPerSecond,
    this.roundTripTime,
  }) {
    if ((estimatedUpstreamBytesPerSecond != null &&
            estimatedUpstreamBytesPerSecond! < 0) ||
        (estimatedDownstreamBytesPerSecond != null &&
            estimatedDownstreamBytesPerSecond! < 0) ||
        (roundTripTime != null && roundTripTime!.isNegative)) {
      throw ArgumentError('Network measurements cannot be negative.');
    }
  }

  final DateTime observedAt;
  final bool connected;
  final bool? metered;
  final int? estimatedUpstreamBytesPerSecond;
  final int? estimatedDownstreamBytesPerSecond;
  final Duration? roundTripTime;
}

class ExecutionBudget {
  ExecutionBudget({
    required this.deadline,
    required this.remainingMemoryBytes,
    required this.remainingTransferBytes,
    required this.remainingAttempts,
  }) {
    if (remainingMemoryBytes < 0 ||
        remainingTransferBytes < 0 ||
        remainingAttempts < 0) {
      throw ArgumentError('Remaining execution budgets cannot be negative.');
    }
  }

  final DateTime deadline;
  final int remainingMemoryBytes;
  final int remainingTransferBytes;
  final int remainingAttempts;
}

/// Read-only local AI cost hint; it does not allocate or restore KV state.
class LocalInferenceEstimate {
  LocalInferenceEstimate({
    required this.estimatedLatency,
    this.estimatedEnergyMicrojoules,
    this.compatiblePrefixTokens,
    this.totalPrefixTokens,
  }) {
    if (estimatedLatency.isNegative ||
        (estimatedEnergyMicrojoules != null &&
            estimatedEnergyMicrojoules! < 0) ||
        (compatiblePrefixTokens != null && compatiblePrefixTokens! < 0) ||
        (totalPrefixTokens != null && totalPrefixTokens! < 0) ||
        (compatiblePrefixTokens != null &&
            totalPrefixTokens != null &&
            compatiblePrefixTokens! > totalPrefixTokens!)) {
      throw ArgumentError('Local inference estimate is inconsistent.');
    }
  }

  final Duration estimatedLatency;
  final int? estimatedEnergyMicrojoules;
  final int? compatiblePrefixTokens;
  final int? totalPrefixTokens;
}
