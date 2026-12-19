import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The implementation chosen for one task.
final class PlacementDecision {
  /// Creates a decision; escalation is planned by M19, not by the baselines.
  PlacementDecision({
    required this.taskId,
    required this.implId,
    required this.site,
    this.escalationPlanned = false,
    this.escalationThreshold,
  }) {
    if (taskId.isEmpty) throw ArgumentError('taskId must not be empty');
    if (implId.isEmpty) throw ArgumentError('implId must not be empty');
    if (escalationThreshold case final value?
        when !(value >= 0 && value <= 1)) {
      throw ArgumentError('escalationThreshold must be between 0 and 1');
    }
    if (escalationThreshold != null && !escalationPlanned) {
      throw ArgumentError('a threshold needs a planned escalation');
    }
  }

  /// Task being placed.
  final String taskId;

  /// Implementation chosen.
  final String implId;

  /// Where it runs.
  final ExecutionSite site;

  /// Whether a cloud retry is planned if the local result is weak.
  final bool escalationPlanned;

  /// Confidence below which the escalation fires.
  final double? escalationThreshold;

  /// JSON form for the decision log.
  Map<String, Object?> toJson() => {
    'taskId': taskId,
    'implId': implId,
    'site': site.wireName,
    'escalationPlanned': escalationPlanned,
    'escalationThreshold': ?escalationThreshold,
  };
}
