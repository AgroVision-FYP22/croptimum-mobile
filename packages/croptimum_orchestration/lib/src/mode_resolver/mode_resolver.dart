import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

class ModeResolverConfig {
  ModeResolverConfig({
    this.maxCapabilityAge = modeResolverMaxCapabilityAge,
    this.policyVersion = modeResolverPolicyVersion,
  }) {
    if (maxCapabilityAge.isNegative || policyVersion.trim().isEmpty) {
      throw ArgumentError('Mode Resolver configuration is invalid.');
    }
  }

  final Duration maxCapabilityAge;
  final String policyVersion;
}

/// Resolves turn ownership once, before planning. A resolved mode is immutable
/// for the turn; task placement cannot change its coordinator or allowed sites.
class ModeResolver {
  ModeResolver({ModeResolverConfig? config})
    : config = config ?? ModeResolverConfig();

  final ModeResolverConfig config;

  ModeResolutionResult resolve(ModeResolutionRequest request) {
    if (request.turnId.trim().isEmpty) {
      return ModeInfeasible(reasons: const ['Turn ID is missing.']);
    }

    final modes = switch (request.preference) {
      ModePreference.mobile => const [ExecutionMode.mobile],
      ModePreference.hybrid => const [ExecutionMode.hybrid],
      ModePreference.cloud => const [ExecutionMode.cloud],
      ModePreference.automatic => automaticModeOrder,
    };
    final reasonsByMode = <ExecutionMode, List<String>>{
      for (final mode in modes) mode: _reasonsFor(request, mode),
    };
    final feasible = [
      for (final mode in modes)
        if (reasonsByMode[mode]!.isEmpty) mode,
    ];

    if (request.preference == ModePreference.automatic) {
      if (feasible.isEmpty) {
        return ModeInfeasible(
          reasons: [
            for (final entry in reasonsByMode.entries)
              '${entry.key.name}: ${entry.value.join(' ')}',
          ],
        );
      }
      return ModeResolved(_resolvedTurn(request, feasible.first));
    }

    if (feasible.isNotEmpty) {
      return ModeResolved(_resolvedTurn(request, feasible.first));
    }

    final alternatives = <ExecutionMode>[
      for (final mode in const [
        ExecutionMode.mobile,
        ExecutionMode.hybrid,
        ExecutionMode.cloud,
      ])
        if (mode != modes.single && _reasonsFor(request, mode).isEmpty) mode,
    ];
    final requestedReasons = reasonsByMode[modes.single]!;
    if (alternatives.isNotEmpty) {
      return ModeNeedsConsent(
        alternatives: alternatives,
        reasons: requestedReasons,
      );
    }
    return ModeInfeasible(reasons: requestedReasons);
  }

  List<String> _reasonsFor(ModeResolutionRequest request, ExecutionMode mode) {
    final profile = request.profile;
    final permissions = request.permissions;
    final capabilities = request.capabilities;
    final reasons = <String>[];

    if (capabilities.observedAt.isAfter(request.now) ||
        request.now.difference(capabilities.observedAt) >
            config.maxCapabilityAge) {
      reasons.add(
        'Capability snapshot is stale; refresh device and gateway status.',
      );
      return reasons;
    }

    final needsLocalCoordinator = mode != ExecutionMode.cloud;
    if (needsLocalCoordinator && !capabilities.localCoordinatorAvailable) {
      reasons.add('The phone cannot coordinate a workflow right now.');
    }
    final needsLocalPlanner =
        needsLocalCoordinator && profile.structuredOperationId == null;
    if (needsLocalPlanner && !capabilities.localPlannerAvailable) {
      reasons.add(
        'The local Planner is unavailable for this free-text request.',
      );
    }

    if (mode == ExecutionMode.mobile) {
      _checkLocalNeeds(profile, capabilities, reasons);
      return reasons;
    }

    if (!permissions.allowCloudDelegation) {
      reasons.add('Cloud use has not been authorized for this turn.');
    }
    if (!capabilities.cloudGatewayReachable) {
      reasons.add('The cloud gateway is unreachable.');
    }
    if (!capabilities.cloudCoordinatorAvailable) {
      reasons.add('The cloud coordinator cannot accept this turn.');
    }

    if (mode == ExecutionMode.cloud) {
      _checkCloudNeeds(profile, permissions, capabilities, reasons);
      return reasons;
    }

    // Hybrid can satisfy request needs locally or through an authorized cloud
    // capability, while keeping the mobile coordinator and Planner required.
    if (profile.requiresLocalHistory &&
        !capabilities.localCapabilities.contains(ModeCapability.localHistory)) {
      reasons.add('Required local history is unavailable on the phone.');
    }
    if (profile.hasPhoto &&
        !capabilities.localCapabilities.contains(
          ModeCapability.photoProcessing,
        ) &&
        !(capabilities.cloudCapabilities.contains(
              ModeCapability.photoProcessing,
            ) &&
            permissions.shareImage)) {
      reasons.add('No authorized photo-processing capability is available.');
    }
    if (profile.requiresCurrentData &&
        !capabilities.localCapabilities.contains(ModeCapability.currentData) &&
        !capabilities.cloudCapabilities.contains(ModeCapability.currentData)) {
      reasons.add('No current-data capability is available.');
    }
    if (profile.structuredOperationId != null &&
        !capabilities.localOperationIds.contains(
          profile.structuredOperationId,
        ) &&
        !(capabilities.cloudOperationIds.contains(
              profile.structuredOperationId,
            ) &&
            _cloudInputsAuthorized(profile, permissions))) {
      reasons.add(
        'The requested operation is not available at an authorized site.',
      );
    }
    if (profile.requiresLocation &&
        !capabilities.localCapabilities.contains(ModeCapability.location) &&
        !(capabilities.cloudCapabilities.contains(ModeCapability.location) &&
            permissions.shareLocation)) {
      reasons.add('Location is required but cannot be shared with the cloud.');
    }
    if (profile.requiresCropContext &&
        !capabilities.localCapabilities.contains(ModeCapability.cropContext) &&
        !(capabilities.cloudCapabilities.contains(ModeCapability.cropContext) &&
            permissions.shareCropContext)) {
      reasons.add(
        'Crop context is required but cannot be shared with the cloud.',
      );
    }
    return reasons;
  }

  void _checkLocalNeeds(
    TurnRequestProfile profile,
    ModeCapabilities capabilities,
    List<String> reasons,
  ) {
    if (profile.hasPhoto &&
        !capabilities.localCapabilities.contains(
          ModeCapability.photoProcessing,
        )) {
      reasons.add('No local photo-processing capability is available.');
    }
    if (profile.requiresCurrentData &&
        !capabilities.localCapabilities.contains(ModeCapability.currentData)) {
      reasons.add('No current data is available locally.');
    }
    if (profile.requiresLocalHistory &&
        !capabilities.localCapabilities.contains(ModeCapability.localHistory)) {
      reasons.add('Required local history is unavailable.');
    }
    if (profile.requiresLocation &&
        !capabilities.localCapabilities.contains(ModeCapability.location)) {
      reasons.add('Location context is unavailable locally.');
    }
    if (profile.requiresCropContext &&
        !capabilities.localCapabilities.contains(ModeCapability.cropContext)) {
      reasons.add('Crop context is unavailable locally.');
    }
    if (profile.structuredOperationId != null &&
        !capabilities.localOperationIds.contains(
          profile.structuredOperationId,
        )) {
      reasons.add('The requested operation is unavailable locally.');
    }
  }

  void _checkCloudNeeds(
    TurnRequestProfile profile,
    ExecutionPermissions permissions,
    ModeCapabilities capabilities,
    List<String> reasons,
  ) {
    if (profile.requiresLocalHistory) {
      reasons.add('This request requires phone-local history.');
    }
    if (profile.hasPhoto &&
        !capabilities.cloudCapabilities.contains(
          ModeCapability.photoProcessing,
        )) {
      reasons.add('The cloud coordinator cannot process this photo request.');
    }
    if (profile.hasPhoto && !permissions.shareImage) {
      reasons.add('Image sharing has not been authorized.');
    }
    if (profile.requiresCurrentData &&
        !capabilities.cloudCapabilities.contains(ModeCapability.currentData)) {
      reasons.add(
        'The cloud coordinator cannot provide the required current data.',
      );
    }
    if (profile.structuredOperationId != null &&
        !capabilities.cloudOperationIds.contains(
          profile.structuredOperationId,
        )) {
      reasons.add('The requested operation is unavailable in the cloud.');
    }
    if (profile.requiresLocation && !permissions.shareLocation) {
      reasons.add('Location sharing has not been authorized.');
    }
    if (profile.requiresLocation &&
        !capabilities.cloudCapabilities.contains(ModeCapability.location)) {
      reasons.add(
        'The cloud coordinator cannot use the requested location context.',
      );
    }
    if (profile.requiresCropContext && !permissions.shareCropContext) {
      reasons.add('Crop-context sharing has not been authorized.');
    }
    if (profile.requiresCropContext &&
        !capabilities.cloudCapabilities.contains(ModeCapability.cropContext)) {
      reasons.add(
        'The cloud coordinator cannot use the requested crop context.',
      );
    }
  }

  bool _cloudInputsAuthorized(
    TurnRequestProfile profile,
    ExecutionPermissions permissions,
  ) =>
      (!profile.hasPhoto || permissions.shareImage) &&
      (!profile.requiresLocation || permissions.shareLocation) &&
      (!profile.requiresCropContext || permissions.shareCropContext);

  ResolvedTurn _resolvedTurn(
    ModeResolutionRequest request,
    ExecutionMode mode,
  ) => ResolvedTurn(
    turnId: request.turnId,
    revision: 1,
    mode: mode,
    coordinator: mode == ExecutionMode.cloud
        ? TurnCoordinator.cloud
        : TurnCoordinator.mobile,
    allowedSites: switch (mode) {
      ExecutionMode.mobile => const {ExecutionSite.local},
      ExecutionMode.hybrid => const {ExecutionSite.local, ExecutionSite.cloud},
      ExecutionMode.cloud => const {ExecutionSite.cloud},
    },
    permissions: request.permissions,
    policyVersion: config.policyVersion,
  );
}
