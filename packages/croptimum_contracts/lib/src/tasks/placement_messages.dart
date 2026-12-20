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
    required this.contractVersion,
    required this.resources,
    required this.network,
    required this.budget,
    required this.now,
    required this.locale,
    Set<String> requiredPrivacyClasses = const {},
    Map<String, ImplementationCostEstimate> estimates = const {},
    this.previousImplementationId,
    this.previousImplementationSelectedAt,
    this.maximumQualityLoss = 1,
    this.localInferenceEstimate,
  }) : candidates = List.unmodifiable(candidates),
       availability = Map.unmodifiable(availability),
       requiredPrivacyClasses = Set.unmodifiable(requiredPrivacyClasses),
       estimates = Map.unmodifiable(estimates) {
    if (inputDigest.isEmpty ||
        contractVersion < 1 ||
        locale.isEmpty ||
        !maximumQualityLoss.isFinite ||
        maximumQualityLoss < 0 ||
        maximumQualityLoss > 1 ||
        (previousImplementationId == null) !=
            (previousImplementationSelectedAt == null)) {
      throw ArgumentError(
        'Placement identity, locale, and quality bound are invalid.',
      );
    }
    if (availability.keys.any(
          (id) => availability[id]!.implementationId != id,
        ) ||
        estimates.keys.any((id) => estimates[id]!.implementationId != id)) {
      throw ArgumentError('Placement map keys must match implementation IDs.');
    }
  }

  final ResolvedTurn turn;
  final ValidatedTask task;
  final List<ImplementationDescriptor> candidates;
  final Map<String, ImplementationAvailability> availability;
  final String inputDigest;
  final int contractVersion;
  final PlacementResourceSnapshot resources;
  final NetworkSnapshot network;
  final ExecutionBudget budget;
  final DateTime now;
  final String locale;
  final Set<String> requiredPrivacyClasses;
  final Map<String, ImplementationCostEstimate> estimates;
  final String? previousImplementationId;
  final DateTime? previousImplementationSelectedAt;
  final double maximumQualityLoss;
  final LocalInferenceEstimate? localInferenceEstimate;
}

/// Calibrated estimate for one candidate at this decision point.
///
/// `qualityLoss` must come from an operation-specific evaluated profile. It is
/// not a model confidence or classifier probability.
class ImplementationCostEstimate {
  ImplementationCostEstimate({
    required this.implementationId,
    required this.observedAt,
    required this.estimatedLatency,
    required this.conservativeLatency,
    required this.estimatedTransferBytes,
    required this.estimatedPeakMemoryBytes,
    required this.qualityLoss,
    this.estimatedEnergyMicrojoules,
    this.failureRate,
  }) {
    if (implementationId.isEmpty ||
        estimatedLatency.isNegative ||
        conservativeLatency.isNegative ||
        estimatedTransferBytes < 0 ||
        estimatedPeakMemoryBytes < 0 ||
        !qualityLoss.isFinite ||
        qualityLoss < 0 ||
        qualityLoss > 1 ||
        (estimatedEnergyMicrojoules != null &&
            estimatedEnergyMicrojoules! < 0) ||
        (failureRate != null &&
            (!failureRate!.isFinite || failureRate! < 0 || failureRate! > 1))) {
      throw ArgumentError('Implementation cost estimate is invalid.');
    }
  }

  final String implementationId;
  final DateTime observedAt;
  final Duration estimatedLatency;
  final Duration conservativeLatency;
  final int estimatedTransferBytes;
  final int estimatedPeakMemoryBytes;
  final double qualityLoss;
  final int? estimatedEnergyMicrojoules;
  final double? failureRate;
}

enum PlacementStatus { selected, wait, unavailable }

class TaskPlacementDecision {
  TaskPlacementDecision({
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
