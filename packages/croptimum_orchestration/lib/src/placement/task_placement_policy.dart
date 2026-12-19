import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

class TaskPlacementPolicyConfig {
  TaskPlacementPolicyConfig({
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
class TaskPlacementPolicy {
  TaskPlacementPolicy({TaskPlacementPolicyConfig? config})
    : config = config ?? TaskPlacementPolicyConfig();

  final TaskPlacementPolicyConfig config;

  TaskPlacementDecision select(PlacementRequest request) {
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
    final feasibleCandidates = <_FeasibleCandidate>[];
    final rejected = <String>[];
    final waitable = <bool>[];
    for (final candidate in request.candidates) {
      if (!ids.add(candidate.implementationId)) {
        rejected.add(
          '${candidate.implementationId}: '
          '${_Infeasibility.duplicateRegistryEntry.message}',
        );
        waitable.add(_Infeasibility.duplicateRegistryEntry.waitable);
        continue;
      }
      final reason = _infeasibility(request, candidate);
      if (reason != null) {
        rejected.add('${candidate.implementationId}: ${reason.message}');
        waitable.add(reason.reason.waitable);
        continue;
      }
      final estimate = request.estimates[candidate.implementationId]!;
      feasibleCandidates.add(_FeasibleCandidate(candidate, estimate));
    }
    // Score every feasible candidate of this decision on one basis: an
    // optional term (energy, failure rate) counts only if EVERY feasible
    // candidate reports it. Otherwise a candidate that omits an estimate would
    // be scored on fewer terms and could look better than one that reports it.
    final useEnergy = feasibleCandidates.every(
      (candidate) => candidate.estimate.estimatedEnergyMicrojoules != null,
    );
    final useFailureRate = feasibleCandidates.every(
      (candidate) => candidate.estimate.failureRate != null,
    );
    final feasible = [
      for (final candidate in feasibleCandidates)
        _ScoredCandidate(
          candidate.implementation,
          candidate.estimate,
          _score(
            candidate.estimate,
            useEnergy: useEnergy,
            useFailureRate: useFailureRate,
          ),
        ),
    ];

    if (feasible.isEmpty) {
      final reason = rejected.isEmpty
          ? 'No implementation is registered for this task.'
          : rejected.join('; ');
      final shouldWait = rejected.isNotEmpty && waitable.every((item) => item);
      return TaskPlacementDecision(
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
    return TaskPlacementDecision(
      status: PlacementStatus.selected,
      implementationId: selected.implementation.implementationId,
      site: selected.implementation.site,
      reason:
          'Lowest feasible normalized cost: ${selected.score.toStringAsFixed(4)}.',
    );
  }

  _InfeasibleCandidate? _infeasibility(
    PlacementRequest request,
    ImplementationDescriptor candidate,
  ) {
    if (candidate.operationId != request.task.operationId) {
      return const _InfeasibleCandidate(_Infeasibility.operationMismatch);
    }
    if (candidate.contractVersion != request.contractVersion) {
      return const _InfeasibleCandidate(_Infeasibility.contractVersionMismatch);
    }
    if (!request.turn.allowedSites.contains(candidate.site)) {
      return const _InfeasibleCandidate(_Infeasibility.siteExcluded);
    }
    if (candidate.site == ExecutionSite.cloud &&
        !request.turn.permissions.allowCloudDelegation) {
      return const _InfeasibleCandidate(_Infeasibility.cloudNotAuthorized);
    }
    if (!candidate.privacyClasses.containsAll(request.requiredPrivacyClasses)) {
      return const _InfeasibleCandidate(_Infeasibility.privacyClassNotAccepted);
    }
    if (candidate.site == ExecutionSite.cloud) {
      final privacyReason = _cloudPrivacyReason(
        request.turn.permissions,
        request.requiredPrivacyClasses,
      );
      if (privacyReason != null) return privacyReason;
      if (!_isFresh(request.network.observedAt, request.now)) {
        return const _InfeasibleCandidate(_Infeasibility.networkStale);
      }
      if (!request.network.connected) {
        return const _InfeasibleCandidate(_Infeasibility.cloudUnreachable);
      }
    }
    if (candidate.supportedLocales.isNotEmpty &&
        !_supportsLocale(candidate.supportedLocales, request.locale)) {
      return _InfeasibleCandidate(
        _Infeasibility.localeUnsupported,
        'implementation does not support locale ${request.locale}',
      );
    }
    final availability = request.availability[candidate.implementationId];
    if (availability == null) {
      return const _InfeasibleCandidate(_Infeasibility.readinessNotReported);
    }
    if (availability.implementationId != candidate.implementationId) {
      return const _InfeasibleCandidate(_Infeasibility.readinessIdMismatch);
    }
    if (!_isFresh(availability.observedAt, request.now)) {
      return const _InfeasibleCandidate(_Infeasibility.readinessStale);
    }
    if (!availability.ready) {
      return _InfeasibleCandidate(
        _Infeasibility.notReady,
        'implementation is not ready: ${availability.reason ?? 'readiness unavailable'}',
      );
    }
    final estimate = request.estimates[candidate.implementationId];
    if (estimate == null) {
      return const _InfeasibleCandidate(_Infeasibility.estimateMissing);
    }
    if (estimate.implementationId != candidate.implementationId) {
      return const _InfeasibleCandidate(_Infeasibility.estimateIdMismatch);
    }
    if (!_isFresh(estimate.observedAt, request.now)) {
      return const _InfeasibleCandidate(_Infeasibility.estimateStale);
    }
    if (estimate.qualityLoss > request.maximumQualityLoss) {
      return const _InfeasibleCandidate(_Infeasibility.qualityLossTooHigh);
    }
    if (request.now
        .add(estimate.conservativeLatency)
        .isAfter(request.budget.deadline)) {
      return const _InfeasibleCandidate(_Infeasibility.latencyExceedsDeadline);
    }
    if (candidate.site == ExecutionSite.local) {
      if (!_isFresh(request.resources.observedAt, request.now)) {
        return const _InfeasibleCandidate(_Infeasibility.resourcesStale);
      }
      if (estimate.estimatedPeakMemoryBytes >
          request.resources.availableMemoryBytes) {
        return const _InfeasibleCandidate(_Infeasibility.deviceMemoryLow);
      }
    }
    if (estimate.estimatedPeakMemoryBytes >
        request.budget.remainingMemoryBytes) {
      return const _InfeasibleCandidate(_Infeasibility.memoryBudgetExceeded);
    }
    if (estimate.estimatedTransferBytes >
        request.budget.remainingTransferBytes) {
      return const _InfeasibleCandidate(_Infeasibility.transferBudgetExceeded);
    }
    if (candidate.site == ExecutionSite.local &&
        (request.resources.thermalState == ThermalState.severe ||
            request.resources.thermalState == ThermalState.critical)) {
      return const _InfeasibleCandidate(_Infeasibility.thermalState);
    }
    return null;
  }

  _InfeasibleCandidate? _cloudPrivacyReason(
    ExecutionPermissions permissions,
    Set<String> classes,
  ) {
    if (classes.contains(placementLocationPrivacyClass) &&
        !permissions.shareLocation) {
      return const _InfeasibleCandidate(_Infeasibility.locationSharingDenied);
    }
    if (classes.contains(placementCropContextPrivacyClass) &&
        !permissions.shareCropContext) {
      return const _InfeasibleCandidate(
        _Infeasibility.cropContextSharingDenied,
      );
    }
    if (classes.contains(placementImagePrivacyClass) &&
        !permissions.shareImage) {
      return const _InfeasibleCandidate(_Infeasibility.imageSharingDenied);
    }
    final unknown = classes.difference({
      placementPublicPrivacyClass,
      placementLocationPrivacyClass,
      placementCropContextPrivacyClass,
      placementImagePrivacyClass,
    });
    if (unknown.isNotEmpty) {
      return _InfeasibleCandidate(
        _Infeasibility.cloudSharingPolicyUndefined,
        'cloud sharing policy is undefined for: ${unknown.toList()..sort()}',
      );
    }
    return null;
  }

  double _score(
    ImplementationCostEstimate estimate, {
    required bool useEnergy,
    required bool useFailureRate,
  }) {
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
    if (useEnergy) {
      weightedCost +=
          config.energyWeight *
          _ratio(
            estimate.estimatedEnergyMicrojoules!,
            config.referenceEnergyMicrojoules,
          );
      activeWeight += config.energyWeight;
    }
    if (useFailureRate) {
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

  TaskPlacementDecision _unavailable(String reason) => TaskPlacementDecision(
    status: PlacementStatus.unavailable,
    reason: reason,
  );
}

class _ScoredCandidate {
  const _ScoredCandidate(this.implementation, this.estimate, this.score);

  final ImplementationDescriptor implementation;
  final ImplementationCostEstimate estimate;
  final double score;
}

class _FeasibleCandidate {
  const _FeasibleCandidate(this.implementation, this.estimate);

  final ImplementationDescriptor implementation;
  final ImplementationCostEstimate estimate;
}

/// Why a candidate cannot be selected. [waitable] marks transient conditions
/// that can change (stale observations, readiness, memory, thermal, network),
/// so the Executor may wait instead of failing the task.
enum _Infeasibility {
  duplicateRegistryEntry(false, 'duplicate registry entry'),
  operationMismatch(false, 'operation does not match the validated task'),
  contractVersionMismatch(
    false,
    'implementation contract version does not match the task',
  ),
  siteExcluded(false, 'execution site is excluded by the fixed turn mode'),
  cloudNotAuthorized(false, 'cloud delegation is not authorized'),
  privacyClassNotAccepted(
    false,
    'implementation does not accept every required input privacy class',
  ),
  locationSharingDenied(false, 'location sharing is not authorized'),
  cropContextSharingDenied(false, 'crop context sharing is not authorized'),
  imageSharingDenied(false, 'image sharing is not authorized'),
  cloudSharingPolicyUndefined(false, 'cloud sharing policy is undefined'),
  networkStale(true, 'network observation is stale'),
  cloudUnreachable(true, 'cloud gateway is unreachable'),
  localeUnsupported(false, 'implementation does not support the locale'),
  readinessNotReported(false, 'readiness was not reported'),
  readinessIdMismatch(
    false,
    'readiness record has a mismatched implementation ID',
  ),
  readinessStale(true, 'implementation readiness observation is stale'),
  notReady(true, 'implementation is not ready'),
  estimateMissing(false, 'no calibrated cost estimate is available'),
  estimateIdMismatch(false, 'cost estimate has a mismatched implementation ID'),
  estimateStale(true, 'cost estimate is stale'),
  qualityLossTooHigh(
    false,
    'estimated quality loss exceeds the operation quality limit',
  ),
  latencyExceedsDeadline(
    false,
    'conservative latency estimate exceeds the task deadline',
  ),
  resourcesStale(true, 'device resource observation is stale'),
  deviceMemoryLow(
    true,
    'estimated peak memory exceeds currently available memory',
  ),
  memoryBudgetExceeded(
    false,
    'estimated peak memory exceeds the remaining turn budget',
  ),
  transferBudgetExceeded(
    false,
    'estimated transfer exceeds the remaining data budget',
  ),
  thermalState(true, 'device thermal state is severe or critical');

  const _Infeasibility(this.waitable, this.message);

  final bool waitable;
  final String message;
}

/// A rejected candidate. [detail] overrides the generic message when the
/// diagnostic carries a dynamic part (locale, readiness reason, classes).
class _InfeasibleCandidate {
  const _InfeasibleCandidate(this.reason, [String? detail]) : _detail = detail;

  final _Infeasibility reason;
  final String? _detail;

  String get message => _detail ?? reason.message;
}
