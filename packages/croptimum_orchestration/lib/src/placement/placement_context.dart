import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'budgets.dart';
import 'implementation_option.dart';
import 'placement_plan.dart';
import 'replan_trigger.dart';
import 'task_graph_view.dart';

/// Everything the policy may read to decide (methodology B1).
final class PlacementContext {
  /// Creates a validated context for decision epoch [epoch] of [turnId].
  PlacementContext({
    required this.turnId,
    required this.epoch,
    required this.mode,
    required this.graph,
    required Map<String, List<ImplementationOption>> options,
    required this.snapshot,
    required this.budgets,
    this.sharing = const SharingPolicy(),
    Map<String, Duration> evidenceAge = const {},
    this.previousPlan,
    required this.trigger,
  }) : options = Map.unmodifiable({
         for (final MapEntry(:key, :value) in options.entries)
           key: List<ImplementationOption>.unmodifiable(value),
       }),
       evidenceAge = Map.unmodifiable(evidenceAge) {
    if (turnId.isEmpty) throw ArgumentError('turnId must not be empty');
    if (epoch < 0) throw ArgumentError('epoch must not be negative');
    if (mode == ExecutionMode.cloud) {
      throw ArgumentError('a cloud-owned turn is not placed on the phone');
    }
    for (final MapEntry(:key, :value) in this.options.entries) {
      for (final option in value) {
        if (option.taskId != key) {
          throw ArgumentError('option ${option.implId} is listed under $key');
        }
      }
    }
    final known = graph.taskIds.toSet();
    for (final id in [...this.options.keys, ...this.evidenceAge.keys]) {
      if (!known.contains(id)) throw ArgumentError('unknown task: $id');
    }
  }

  /// Turn being placed.
  final String turnId;

  /// Number of this decision epoch within the turn, from 0.
  final int epoch;

  /// The turn's mode: Mobile or Hybrid.
  final ExecutionMode mode;

  /// The validated task graph.
  final TaskGraphView graph;

  /// Candidate implementations by task, in Registry order. A task with no entry
  /// has no implementation.
  final Map<String, List<ImplementationOption>> options;

  /// Device and link readings at this epoch.
  final PlacementSnapshot snapshot;

  /// What is left to spend.
  final Budgets budgets;

  /// What the user lets leave the phone.
  final SharingPolicy sharing;

  /// Age of the cached evidence each live-data task would use, by task. A task
  /// with no entry has unknown evidence age.
  final Map<String, Duration> evidenceAge;

  /// The plan of the previous epoch, for plan inertia (M13).
  final PlacementPlan? previousPlan;

  /// Why placement is being asked.
  final ReplanTrigger trigger;
}
