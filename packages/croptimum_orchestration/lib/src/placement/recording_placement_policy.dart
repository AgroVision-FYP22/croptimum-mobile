import 'placement_context.dart';
import 'placement_plan.dart';
import 'placement_policy.dart';
import 'placement_telemetry.dart';

/// Wraps a policy so that every `plan` call writes exactly one
/// `placement_decision` record.
///
/// The Executor holds this instead of the bare policy, so a plan cannot be made
/// without being logged.
final class RecordingPlacementPolicy implements PlacementPolicy {
  /// Wraps [_policy], logging through [_telemetry].
  RecordingPlacementPolicy(this._policy, this._telemetry);

  final PlacementPolicy _policy;
  final PlacementTelemetry _telemetry;

  @override
  String get name => _policy.name;

  @override
  PlacementPlan plan(PlacementContext context) =>
      _telemetry.planAndRecord(_policy, context);
}
