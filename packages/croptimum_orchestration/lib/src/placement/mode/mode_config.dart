import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Limits the Mode Resolver checks. Defaults follow methodology B6.
final class ModeConfig {
  /// Creates validated limits. The gateway is not configured by default.
  ModeConfig({
    this.batteryCritical = 0.10,
    this.thermalGate = ThermalLevel.severe,
    this.memoryMargin = 0.20,
    this.rttLimitMs = 1500,
    this.failureLimit = 0.30,
    this.coverageMin = 0.8,
    this.gatewayConfigured = false,
    Set<String> datedLiveDataOps = const {'weather.forecast'},
    Set<String> locationOps = const {'weather.forecast'},
  }) : datedLiveDataOps = Set.unmodifiable(datedLiveDataOps),
       locationOps = Set.unmodifiable(locationOps) {
    _checkUnit(batteryCritical, 'batteryCritical');
    _checkUnit(failureLimit, 'failureLimit');
    _checkUnit(coverageMin, 'coverageMin');
    if (!(memoryMargin >= 0 && memoryMargin.isFinite)) {
      throw ArgumentError('memoryMargin must be finite and not negative');
    }
    if (!(rttLimitMs >= 0 && rttLimitMs.isFinite)) {
      throw ArgumentError('rttLimitMs must be finite and not negative');
    }
  }

  static void _checkUnit(double value, String name) {
    if (!(value >= 0 && value <= 1)) {
      throw ArgumentError('$name must be between 0 and 1');
    }
  }

  /// Battery level at or below which local planning stops unless charging.
  final double batteryCritical;

  /// Heat level at which the phone stops planning and counts as too hot.
  final ThermalLevel thermalGate;

  /// Share of the model's peak memory that must stay free on top of it.
  final double memoryMargin;

  /// Slowest round-trip time that still allows the cloud, in milliseconds.
  final double rttLimitMs;

  /// Highest recent failure rate that still allows the cloud.
  final double failureLimit;

  /// Share of likely operations that need a ready local implementation.
  final double coverageMin;

  /// Whether a Cloud Gateway is configured; false until phase 2.
  final bool gatewayConfigured;

  /// Live-data operations whose local implementation may answer from cached
  /// data. The app gets this from `PlacementConfig.modeConfig`, which derives
  /// it from `freshness.cachedAllowedWithFlag`, so there is one source.
  final Set<String> datedLiveDataOps;

  /// Operations that send the field location when they run in the cloud. A
  /// known location counts as shared only if a likely operation is in this
  /// set. `PlacementConfig.modeConfig` derives it from each operation's
  /// sensitive inputs.
  final Set<String> locationOps;

  /// Memory a model with [peakBytes] needs free: the peak plus [margin] of it,
  /// rounded up. Shared by the resolver and the placement memory gate so that
  /// both round the same way.
  static int requiredMemoryBytes(int peakBytes, double margin) =>
      // Rounding guards against floating-point noise in peak * (1 + margin).
      (peakBytes * (1 + margin) - 1e-6).ceil();
}
