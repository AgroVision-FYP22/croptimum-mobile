import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

class PlacementPolicyConfig {
  PlacementPolicyConfig({
    this.maxObservationAge = placementDefaultMaxObservationAge,
    this.referenceLatency = placementDefaultReferenceLatency,
    this.referenceEnergyMicrojoules =
        placementDefaultReferenceEnergyMicrojoules,
    this.referenceTransferBytes = placementDefaultReferenceTransferBytes,
    this.timeWeight = placementDefaultTimeWeight,
    this.energyWeight = placementDefaultEnergyWeight,
    this.transferWeight = placementDefaultTransferWeight,
    this.failureWeight = placementDefaultFailureWeight,
    this.hysteresisWindow = const Duration(seconds: 30),
  }) {
    if (maxObservationAge.isNegative ||
        referenceLatency <= Duration.zero ||
        referenceEnergyMicrojoules <= 0 ||
        referenceTransferBytes <= 0 ||
        !timeWeight.isFinite ||
        !energyWeight.isFinite ||
        !transferWeight.isFinite ||
        !failureWeight.isFinite ||
        timeWeight < 0 ||
        energyWeight < 0 ||
        transferWeight < 0 ||
        failureWeight < 0 ||
        timeWeight + energyWeight + transferWeight + failureWeight <= 0 ||
        hysteresisWindow.isNegative) {
      throw ArgumentError('Placement policy configuration is invalid.');
    }
  }

  final Duration maxObservationAge;
  final Duration referenceLatency;
  final int referenceEnergyMicrojoules;
  final int referenceTransferBytes;
  final double timeWeight;
  final double energyWeight;
  final double transferWeight;
  final double failureWeight;
  final Duration hysteresisWindow;
}

/// Deterministically filters infeasible implementations, then ranks the
/// remaining candidates using calibrated estimates. It never dispatches work.
class PlacementPolicy {
  PlacementPolicy({PlacementPolicyConfig? config})
    : config = config ?? PlacementPolicyConfig();

  final PlacementPolicyConfig config;

  PlacementDecision select(PlacementRequest request) {
    if (request.budget.remainingAttempts == 0) {
      return _unavailable('The turn has no execution attempts remaining.');
    }
    if (request.turn.coordinator != TurnCoordinator.mobile) {
      return _unavailable(
        'Placement Policy only handles mobile-owned turns; cloud-owned turns use the cloud coordinator.',
      );
    }
    if (request.now.isAfter(request.budget.deadline)) {
      return _unavailable('The task deadline has expired.');
    }

    final ids = <String>{};
    final feasible = <_ScoredCandidate>[];
    final rejected = <String>[];
    final waitable = <bool>[];
    for (final candidate in request.candidates) {
      if (!ids.add(candidate.implementationId)) {
        rejected.add('${candidate.implementationId}: duplicate registry entry');
        waitable.add(false);
        continue;
      }
      final reason = _infeasibility(request, candidate);
      if (reason != null) {
        rejected.add('${candidate.implementationId}: $reason');
        waitable.add(_isWaitable(reason));
        continue;
      }
      final estimate = request.estimates[candidate.implementationId]!;
      feasible.add(_ScoredCandidate(candidate, estimate, _score(estimate)));
    }

    if (feasible.isEmpty) {
      final reason = rejected.isEmpty
          ? 'No implementation is registered for this task.'
          : rejected.join('; ');
      final shouldWait = rejected.isNotEmpty && waitable.every((item) => item);
      return PlacementDecision(
        status: shouldWait ? PlacementStatus.wait : PlacementStatus.unavailable,
        reason: reason,
        retryWhenConditionsChange: shouldWait,
      );
    }

    feasible.sort((a, b) {
      final scoreOrder = a.score.compareTo(b.score);
      return scoreOrder != 0
          ? scoreOrder
          : a.implementation.implementationId.compareTo(
              b.implementation.implementationId,
            );
    });
    var selected = feasible.first;
    final previousId = request.previousImplementationId;
    final selectedAt = request.previousImplementationSelectedAt;
    if (previousId != null &&
        selectedAt != null &&
        !request.now.isBefore(selectedAt) &&
        request.now.difference(selectedAt) <= config.hysteresisWindow) {
      for (final candidate in feasible) {
        if (candidate.implementation.implementationId == previousId &&
            candidate.score <=
                selected.score * (1 + placementHysteresisFraction)) {
          selected = candidate;
          break;
        }
      }
    }
    return PlacementDecision(
      status: PlacementStatus.selected,
      implementationId: selected.implementation.implementationId,
      site: selected.implementation.site,
      reason:
          'Lowest feasible normalized cost: ${selected.score.toStringAsFixed(4)}.',
    );
  }

  String? _infeasibility(
    PlacementRequest request,
    ImplementationDescriptor candidate,
  ) {
    if (candidate.operationId != request.task.operationId) {
      return 'operation does not match the validated task';
    }
    if (candidate.contractVersion != request.contractVersion) {
      return 'implementation contract version does not match the task';
    }
    if (!request.turn.allowedSites.contains(candidate.site)) {
      return 'execution site is excluded by the fixed turn mode';
    }
    if (candidate.site == ExecutionSite.cloud &&
        !request.turn.permissions.allowCloudDelegation) {
      return 'cloud delegation is not authorized';
    }
    if (!candidate.privacyClasses.containsAll(request.requiredPrivacyClasses)) {
      return 'implementation does not accept every required input privacy class';
    }
    if (candidate.site == ExecutionSite.cloud) {
      final privacyReason = _cloudPrivacyReason(
        request.turn.permissions,
        request.requiredPrivacyClasses,
      );
      if (privacyReason != null) return privacyReason;
      if (!_isFresh(request.network.observedAt, request.now)) {
        return 'network observation is stale';
      }
      if (!request.network.connected) return 'cloud gateway is unreachable';
    }
    if (candidate.supportedLocales.isNotEmpty &&
        !_supportsLocale(candidate.supportedLocales, request.locale)) {
      return 'implementation does not support locale ${request.locale}';
    }
    final availability = request.availability[candidate.implementationId];
    if (availability == null) return 'readiness was not reported';
    if (availability.implementationId != candidate.implementationId) {
      return 'readiness record has a mismatched implementation ID';
    }
    if (!_isFresh(availability.observedAt, request.now)) {
      return 'implementation readiness observation is stale';
    }
    if (!availability.ready) {
      return 'implementation is not ready: ${availability.reason ?? 'readiness unavailable'}';
    }
    final estimate = request.estimates[candidate.implementationId];
    if (estimate == null) return 'no calibrated cost estimate is available';
    if (estimate.implementationId != candidate.implementationId) {
      return 'cost estimate has a mismatched implementation ID';
    }
    if (!_isFresh(estimate.observedAt, request.now)) {
      return 'cost estimate is stale';
    }
    if (estimate.qualityLoss > request.maximumQualityLoss) {
      return 'estimated quality loss exceeds the operation quality limit';
    }
    if (request.now
        .add(estimate.conservativeLatency)
        .isAfter(request.budget.deadline)) {
      return 'conservative latency estimate exceeds the task deadline';
    }
    if (candidate.site == ExecutionSite.local) {
      if (!_isFresh(request.resources.observedAt, request.now)) {
        return 'device resource observation is stale';
      }
      if (estimate.estimatedPeakMemoryBytes >
          request.resources.availableMemoryBytes) {
        return 'estimated peak memory exceeds currently available memory';
      }
    }
    if (estimate.estimatedPeakMemoryBytes >
        request.budget.remainingMemoryBytes) {
      return 'estimated peak memory exceeds the remaining turn budget';
    }
    if (estimate.estimatedTransferBytes >
        request.budget.remainingTransferBytes) {
      return 'estimated transfer exceeds the remaining data budget';
    }
    if (candidate.site == ExecutionSite.local &&
        (request.resources.thermalState == ThermalState.severe ||
            request.resources.thermalState == ThermalState.critical)) {
      return 'device thermal state is severe or critical';
    }
    return null;
  }

  String? _cloudPrivacyReason(
    ExecutionPermissions permissions,
    Set<String> classes,
  ) {
    if (classes.contains(placementLocationPrivacyClass) &&
        !permissions.shareLocation) {
      return 'location sharing is not authorized';
    }
    if (classes.contains(placementCropContextPrivacyClass) &&
        !permissions.shareCropContext) {
      return 'crop context sharing is not authorized';
    }
    if (classes.contains(placementImagePrivacyClass) &&
        !permissions.shareImage) {
      return 'image sharing is not authorized';
    }
    final unknown = classes.difference({
      placementPublicPrivacyClass,
      placementLocationPrivacyClass,
      placementCropContextPrivacyClass,
      placementImagePrivacyClass,
    });
    if (unknown.isNotEmpty) {
      return 'cloud sharing policy is undefined for: ${unknown.toList()..sort()}';
    }
    return null;
  }

  double _score(ImplementationCostEstimate estimate) {
    var weightedCost =
        config.timeWeight *
            _ratio(
              estimate.estimatedLatency.inMicroseconds,
              config.referenceLatency.inMicroseconds,
            ) +
        config.transferWeight *
            _ratio(
              estimate.estimatedTransferBytes,
              config.referenceTransferBytes,
            );
    var activeWeight = config.timeWeight + config.transferWeight;
    if (estimate.estimatedEnergyMicrojoules != null) {
      weightedCost +=
          config.energyWeight *
          _ratio(
            estimate.estimatedEnergyMicrojoules!,
            config.referenceEnergyMicrojoules,
          );
      activeWeight += config.energyWeight;
    }
    if (estimate.failureRate != null) {
      weightedCost += config.failureWeight * estimate.failureRate!;
      activeWeight += config.failureWeight;
    }
    return weightedCost / activeWeight;
  }

  double _ratio(num value, num reference) =>
      (value / reference).clamp(0, placementMaximumRatio).toDouble();

  bool _isFresh(DateTime observedAt, DateTime now) {
    if (observedAt.isAfter(now)) return false;
    return now.difference(observedAt) <= config.maxObservationAge;
  }

  bool _supportsLocale(Set<String> supported, String locale) {
    final normalized = locale.toLowerCase().replaceAll('_', '-');
    return supported.any((value) {
      final candidate = value.toLowerCase().replaceAll('_', '-');
      return candidate == normalized ||
          normalized.startsWith('$candidate-') ||
          candidate.startsWith('$normalized-');
    });
  }

  bool _isWaitable(String reason) =>
      reason.contains('stale') ||
      reason.contains('not ready') ||
      reason.contains('unreachable') ||
      reason.contains('currently available memory') ||
      reason.contains('thermal state');

  PlacementDecision _unavailable(String reason) =>
      PlacementDecision(status: PlacementStatus.unavailable, reason: reason);
}

class _ScoredCandidate {
  const _ScoredCandidate(this.implementation, this.estimate, this.score);

  final ImplementationDescriptor implementation;
  final ImplementationCostEstimate estimate;
  final double score;
}
