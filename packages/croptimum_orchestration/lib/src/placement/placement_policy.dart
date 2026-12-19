import 'placement_context.dart';
import 'placement_plan.dart';

/// Recommends where each remaining task should run.
///
/// Implementations are pure: the same context gives the same plan, with no I/O
/// and no clock. The Executor dispatches, logs and retries.
abstract interface class PlacementPolicy {
  /// Stable name written to the decision log.
  String get name;

  /// Recommends placements for the remaining tasks of [context].
  PlacementPlan plan(PlacementContext context);
}
