import '../agents/operation_spec.dart';
import '../execution/resolved_turn.dart';
import '../planning/planning_messages.dart';
import '../resources/execution_observations.dart';

class PlacementRequest {
  PlacementRequest({
    required this.turn,
    required this.task,
    required List<ImplementationDescriptor> candidates,
    required Map<String, ImplementationAvailability> availability,
    required this.inputDigest,
    required this.resources,
    required this.network,
    required this.budget,
    this.localInferenceEstimate,
  }) : candidates = List.unmodifiable(candidates),
       availability = Map.unmodifiable(availability);

  final ResolvedTurn turn;
  final ValidatedTask task;
  final List<ImplementationDescriptor> candidates;
  final Map<String, ImplementationAvailability> availability;
  final String inputDigest;
  final ResourceSnapshot resources;
  final NetworkSnapshot network;
  final ExecutionBudget budget;
  final LocalInferenceEstimate? localInferenceEstimate;
}

enum PlacementStatus { selected, wait, unavailable }

class PlacementDecision {
  PlacementDecision({
    required this.status,
    this.implementationId,
    this.site,
    this.reason,
    this.retryWhenConditionsChange = false,
  }) {
    final selected = status == PlacementStatus.selected;
    if (selected != (implementationId != null && site != null)) {
      throw ArgumentError(
        'A selected placement must include exactly one implementation and site.',
      );
    }
    if (status != PlacementStatus.selected &&
        (implementationId != null || site != null)) {
      throw ArgumentError(
        'An infeasible placement cannot include an implementation.',
      );
    }
    if (status != PlacementStatus.selected &&
        (reason == null || reason!.isEmpty)) {
      throw ArgumentError('An infeasible placement requires a reason.');
    }
    if (status != PlacementStatus.wait && retryWhenConditionsChange) {
      throw ArgumentError(
        'Only a waiting placement can request reconsideration.',
      );
    }
  }

  final PlacementStatus status;
  final String? implementationId;
  final ExecutionSite? site;
  final String? reason;
  final bool retryWhenConditionsChange;
}
