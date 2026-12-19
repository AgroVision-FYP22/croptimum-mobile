/// Reason codes a [ModeDecision] can carry.
abstract final class ReasonCodes {
  /// The fixed preference is feasible and was used.
  static const String prefFeasible = 'pref_feasible';

  /// The fixed preference is infeasible.
  static const String prefInfeasible = 'pref_infeasible';

  /// Auto chose Hybrid.
  static const String autoHybrid = 'auto_hybrid';

  /// Auto chose Cloud.
  static const String autoCloud = 'auto_cloud';

  /// Auto chose Mobile.
  static const String autoMobile = 'auto_mobile';

  /// A mode from the fallback list was used.
  static const String fallbackUsed = 'fallback_used';

  /// A Hybrid preference could not be met only because the phone cannot plan,
  /// so Cloud was chosen without consulting the fallback list.
  static const String hybridCannotPlanCloud = 'hybrid_cannot_plan_cloud';

  /// No mode is feasible.
  static const String noMode = 'no_mode';

  /// The link is not up.
  static const String linkDown = 'link_down';

  /// The round-trip time is above its limit.
  static const String linkSlow = 'link_slow';

  /// The recent failure rate is above its limit.
  static const String linkUnreliable = 'link_unreliable';

  /// No Cloud Gateway is configured.
  static const String gatewayNotConfigured = 'gateway_not_configured';

  /// The sharing policy forbids sending something the request contains.
  static const String sharingForbids = 'sharing_forbids';

  /// The phone cannot plan the turn.
  static const String cannotPlan = 'cannot_plan';

  /// Detail of [cannotPlan]: the planning model is not installed.
  static const String cannotPlanSlmMissing = 'cannot_plan.slm_missing';

  /// Detail of [cannotPlan]: the model's memory need is unknown.
  static const String cannotPlanSlmSizeUnknown = 'cannot_plan.slm_size_unknown';

  /// Detail of [cannotPlan]: free memory is short of, or unknown against, the
  /// model's need.
  static const String cannotPlanMemory = 'cannot_plan.memory';

  /// Detail of [cannotPlan]: the phone is too hot, or its heat is unknown.
  static const String cannotPlanThermal = 'cannot_plan.thermal';

  /// Detail of [cannotPlan]: the battery is too low, or unknown, and the phone
  /// is not known to be charging.
  static const String cannotPlanBattery = 'cannot_plan.battery';

  /// Too few likely operations have a ready local implementation.
  static const String lowCoverage = 'low_coverage';

  /// Live data is needed and no local implementation can supply it.
  static const String liveDataUnavailable = 'live_data_unavailable';

  /// Auto skipped Hybrid because planning on the phone costs too much.
  static const String planningTooCostly = 'planning_too_costly';

  /// A reading a check needs is unknown; [field] names the reading.
  static String snapshotUnknown(String field) => 'snapshot_unknown_$field';
}

/// Capability warning codes a [ModeDecision] can carry.
abstract final class ModeWarnings {
  /// Cached, possibly out-of-date data will answer for [op].
  static String cachedData(String op) => 'cached_data.$op';
}
