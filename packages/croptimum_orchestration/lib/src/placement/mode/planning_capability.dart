/// What the phone can do about planning, supplied by the app.
final class PlanningCapability {
  /// Creates validated capability facts.
  PlanningCapability({
    required this.fastPathEligible,
    required this.slmInstalled,
    this.slmPeakBytes,
    this.planningEnergyMj,
  }) {
    if (slmPeakBytes case final value? when value <= 0) {
      throw ArgumentError('slmPeakBytes must be positive');
    }
    if (planningEnergyMj case final value? when value < 0) {
      throw ArgumentError('planningEnergyMj must not be negative');
    }
  }

  /// Whether a deterministic path builds the plan, so no SLM call is needed.
  final bool fastPathEligible;

  /// Whether the planning model is on the device.
  final bool slmInstalled;

  /// Peak memory of the model plus its KV cache, in bytes.
  final int? slmPeakBytes;

  /// Estimated energy of one planning call, in millijoules.
  final int? planningEnergyMj;
}
