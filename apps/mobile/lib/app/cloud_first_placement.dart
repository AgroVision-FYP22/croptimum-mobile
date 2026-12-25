import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

/// An app rule, not the placement method being studied: in a hybrid turn the
/// cloud takes a task when every check of the Placement Policy allows it, and
/// otherwise the policy chooses among the phone's implementations. Other turns
/// are placed by the policy unchanged. See ADR 0022.
class CloudFirstPlacementPolicy extends TaskPlacementPolicy {
  @override
  TaskPlacementDecision select(PlacementRequest request) {
    if (request.turn.mode != ExecutionMode.hybrid) return super.select(request);
    final cloud = super.select(placementAt(request, ExecutionSite.cloud));
    return cloud.status == PlacementStatus.selected
        ? cloud
        : super.select(placementAt(request, ExecutionSite.local));
  }
}

/// [request] with only the implementations that run at [site].
PlacementRequest placementAt(PlacementRequest request, ExecutionSite site) =>
    PlacementRequest(
      turn: request.turn,
      task: request.task,
      candidates: [
        for (final candidate in request.candidates)
          if (candidate.site == site) candidate,
      ],
      availability: request.availability,
      inputDigest: request.inputDigest,
      contractVersion: request.contractVersion,
      resources: request.resources,
      network: request.network,
      budget: request.budget,
      now: request.now,
      locale: request.locale,
      requiredPrivacyClasses: request.requiredPrivacyClasses,
      estimates: request.estimates,
      maximumQualityLoss: request.maximumQualityLoss,
      previousImplementationId: request.previousImplementationId,
      previousImplementationSelectedAt:
          request.previousImplementationSelectedAt,
      localInferenceEstimate: request.localInferenceEstimate,
    );
