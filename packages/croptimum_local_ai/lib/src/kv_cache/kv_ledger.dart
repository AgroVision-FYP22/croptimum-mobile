import 'package:croptimum_contracts/croptimum_contracts.dart';

enum KvMemoryBasis { fresh, stale, unknown }

enum KvPressure { normal, low, critical, unknown }

/// Provisional, configurable thresholds. None of these values were tuned on
/// held-out data; they must be frozen on development workloads first.
final class KvBudgetConfig {
  const KvBudgetConfig({
    this.appBudgetBytes,
    this.safetyReserveBytes = 256 * 1024 * 1024,
    this.lowPressureFreeBytes = 384 * 1024 * 1024,
    this.maxReadingAge = const Duration(seconds: 15),
    this.unknownAllowanceBytes = 0,
    this.restoreStagingBytes = 0,
    this.hysteresis = const Duration(seconds: 20),
  });

  /// Application memory budget B. Null means only system headroom applies.
  final int? appBudgetBytes;
  final int safetyReserveBytes;

  /// Estimated free bytes below which retention of inactive states stops.
  final int lowPressureFreeBytes;
  final Duration maxReadingAge;

  /// What an unknown or stale reading is allowed to admit. Zero is the
  /// conservative default: unknown never means unlimited.
  final int unknownAllowanceBytes;

  /// Temporary buffer needed by a restore, if the adapter stages the file.
  final int restoreStagingBytes;

  /// Minimum time at normal pressure before retention resumes after a release.
  final Duration hysteresis;
}

/// An estimate of what the application may still allocate. It is derived from
/// platform observations and is not a guaranteed allocatable amount.
final class KvBudget {
  const KvBudget({
    required this.basis,
    required this.pressure,
    required this.freeBytes,
    required this.reason,
    this.observedAt,
  });

  final KvMemoryBasis basis;
  final KvPressure pressure;
  final int freeBytes;
  final String reason;
  final Duration? observedAt;
}

/// Pure budget computation, shared by every policy mode so that arms differ
/// only in what they do with the numbers.
KvBudget computeKvBudget({
  required ResourceReading<MemoryState> reading,
  required Duration now,
  required KvBudgetConfig config,
  int committedBytes = 0,
}) {
  final state = reading.value;
  if (state == null || reading.observedAt == null) {
    return KvBudget(
      basis: KvMemoryBasis.unknown,
      pressure: KvPressure.unknown,
      freeBytes: config.unknownAllowanceBytes,
      reason: 'memory_unknown',
    );
  }
  if (!reading.wasSampledWithin(now, config.maxReadingAge)) {
    return KvBudget(
      basis: KvMemoryBasis.stale,
      pressure: KvPressure.unknown,
      freeBytes: config.unknownAllowanceBytes,
      reason: 'memory_stale',
      observedAt: reading.observedAt,
    );
  }
  final available = state.availableBytes;
  if (available == null) {
    return KvBudget(
      basis: KvMemoryBasis.unknown,
      pressure: KvPressure.unknown,
      freeBytes: config.unknownAllowanceBytes,
      reason: 'available_bytes_missing',
      observedAt: reading.observedAt,
    );
  }
  var headroom = available - (state.thresholdBytes ?? 0);
  var reason = 'system_headroom';
  final budget = config.appBudgetBytes;
  if (budget != null) {
    final rss = state.processRssBytes;
    if (rss == null) {
      return KvBudget(
        basis: KvMemoryBasis.unknown,
        pressure: KvPressure.unknown,
        freeBytes: config.unknownAllowanceBytes,
        reason: 'rss_missing_with_app_budget',
        observedAt: reading.observedAt,
      );
    }
    if (budget - rss < headroom) {
      headroom = budget - rss;
      reason = 'app_budget';
    }
  }
  final free = (headroom - config.safetyReserveBytes - committedBytes).clamp(
    0,
    1 << 62,
  );
  final KvPressure pressure;
  if (state.lowMemory == true || free == 0) {
    pressure = KvPressure.critical;
    reason = state.lowMemory == true ? 'system_low_memory' : reason;
  } else if (free < config.lowPressureFreeBytes) {
    pressure = KvPressure.low;
  } else {
    pressure = KvPressure.normal;
  }
  return KvBudget(
    basis: KvMemoryBasis.fresh,
    pressure: pressure,
    freeBytes: free,
    reason: reason,
    observedAt: reading.observedAt,
  );
}
