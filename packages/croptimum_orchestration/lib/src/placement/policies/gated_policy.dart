import '../gate_rejection.dart';
import '../gates.dart';
import '../implementation_option.dart';
import '../placement_config.dart';
import '../placement_context.dart';
import '../placement_decision.dart';
import '../placement_plan.dart';
import '../placement_policy.dart';

/// Shared body of the baseline policies.
///
/// It gates every option of every remaining task, then lets the subclass say in
/// what order it prefers a task's options. The first option that passed the
/// gates wins. A subclass never sees the gates, so no policy can choose an
/// option a gate removed.
abstract class GatedPolicy implements PlacementPolicy {
  /// Creates a policy that applies the gates of [config].
  GatedPolicy(this.config);

  /// Binding constraint when the policy's own rule decided.
  static const String policyRule = 'policy_rule';

  /// Binding constraint when a task has no implementation at all.
  static const String noOptions = 'no_options';

  /// The concession recorded for [taskId] when its local option answers from
  /// cached evidence that is not known to be fresh.
  static String cachedEvidenceConcession(String taskId) =>
      'cached_evidence:$taskId';

  /// Binding constraint when the turn's Mobile mode removed the policy's first
  /// choice, which was a cloud option. The mode decided it, not a resource.
  static const String modeMobile = 'mode_mobile';

  /// Binding constraint when a gate removed the policy's first choice.
  static String gateConstraint(GateCode gate) =>
      gate == GateCode.modeForbids ? modeMobile : 'gate:${gate.wireName}';

  /// Limits and thresholds applied.
  final PlacementConfig config;

  /// [options] of [taskId] in the order this policy prefers them, leaving out
  /// any it would never use. Ignores the gates and must be a pure function of
  /// its arguments.
  List<ImplementationOption> preferenceOrder(
    String taskId,
    List<ImplementationOption> options,
    PlacementContext context,
  );

  @override
  PlacementPlan plan(PlacementContext context) {
    final ready = context.graph.readyTaskIds;
    final commitNow = <PlacementDecision>[];
    final tentative = <String, PlacementDecision>{};
    final blocked = <String>[];
    final rejections = <String, List<GateRejection>>{};
    final relaxed = <String>[];
    var binding = policyRule;

    for (final taskId in context.graph.remainingTaskIds.toList()..sort()) {
      final options = context.options[taskId] ?? const <ImplementationOption>[];
      final rejectionOf = <ImplementationOption, GateRejection>{};
      for (final option in options) {
        final rejection = Gates.firstRejection(option, context, config);
        if (rejection != null) rejectionOf[option] = rejection;
      }
      if (rejectionOf.isNotEmpty) {
        rejections[taskId] = rejectionOf.values.toList();
      }

      final ordered = preferenceOrder(taskId, options, context);
      final chosen = ordered
          .where((option) => !rejectionOf.containsKey(option))
          .firstOrNull;

      var taskBinding = policyRule;
      if (options.isEmpty) {
        taskBinding = noOptions;
      } else if (ordered.isNotEmpty && chosen != ordered.first) {
        taskBinding = gateConstraint(rejectionOf[ordered.first]!.gate);
      }
      if (binding == policyRule) binding = taskBinding;

      if (chosen == null) {
        blocked.add(taskId);
        continue;
      }
      if (Gates.usesCachedEvidence(chosen, context, config)) {
        relaxed.add(cachedEvidenceConcession(taskId));
      }
      final decision = PlacementDecision(
        taskId: taskId,
        implId: chosen.implId,
        site: chosen.site,
      );
      if (ready.contains(taskId)) {
        commitNow.add(decision);
      } else {
        tentative[taskId] = decision;
      }
    }

    return PlacementPlan(
      planId: '${context.turnId}#${context.epoch}',
      commitNow: commitNow,
      tentative: tentative,
      relaxedConstraints: relaxed,
      bindingConstraint: binding,
      blockedTaskIds: blocked,
      rejections: rejections,
    );
  }
}
