import 'gate_rejection.dart';
import 'placement_decision.dart';
import 'plan_estimate.dart';
import 'runner_up.dart';

/// What the policy recommends at one decision epoch (methodology B1).
final class PlacementPlan {
  /// Creates a plan. Only ready tasks belong in [commitNow].
  PlacementPlan({
    required this.planId,
    required List<PlacementDecision> commitNow,
    required Map<String, PlacementDecision> tentative,
    this.estimate,
    List<String> relaxedConstraints = const [],
    required this.bindingConstraint,
    required List<String> blockedTaskIds,
    required Map<String, List<GateRejection>> rejections,
    this.plansEvaluated = 1,
    this.runnerUp,
  }) : commitNow = List.unmodifiable(commitNow),
       tentative = Map.unmodifiable(tentative),
       relaxedConstraints = List.unmodifiable(relaxedConstraints),
       blockedTaskIds = List.unmodifiable(blockedTaskIds),
       rejections = Map.unmodifiable({
         for (final MapEntry(:key, :value) in rejections.entries)
           key: List<GateRejection>.unmodifiable(value),
       }) {
    if (planId.isEmpty) throw ArgumentError('planId must not be empty');
    if (bindingConstraint.isEmpty) {
      throw ArgumentError('bindingConstraint must not be empty');
    }
    if (plansEvaluated < 0) {
      throw ArgumentError('plansEvaluated must not be negative');
    }
    final committed = {for (final d in this.commitNow) d.taskId};
    if (committed.length != this.commitNow.length) {
      throw ArgumentError('a task is committed twice');
    }
    if (committed.any(this.tentative.containsKey)) {
      throw ArgumentError('a task is both committed and tentative');
    }
    if (committed.any(this.blockedTaskIds.contains) ||
        this.tentative.keys.any(this.blockedTaskIds.contains)) {
      throw ArgumentError('a blocked task cannot also be placed');
    }
  }

  /// Identifies this plan: the turn and the epoch that produced it.
  final String planId;

  /// Decisions for ready tasks, to dispatch now.
  final List<PlacementDecision> commitNow;

  /// Advisory choices for tasks that are not ready yet, by task.
  final Map<String, PlacementDecision> tentative;

  /// Expected cost of the whole plan, if estimated.
  final PlanEstimate? estimate;

  /// Constraints given up to find a plan, in the order given up.
  final List<String> relaxedConstraints;

  /// What decided the plan: `gate:<code>`, `policy_rule` or `no_options`.
  final String bindingConstraint;

  /// Tasks with no feasible implementation.
  final List<String> blockedTaskIds;

  /// Every option a gate removed, by task.
  final Map<String, List<GateRejection>> rejections;

  /// How many complete plans were compared.
  final int plansEvaluated;

  /// The next-best plan, if one was found.
  final RunnerUp? runnerUp;
}
