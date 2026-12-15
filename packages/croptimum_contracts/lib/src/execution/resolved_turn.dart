import 'execution_mode.dart';

enum ModePreference { mobile, hybrid, cloud, automatic }

class TurnRequestProfile {
  const TurnRequestProfile({
    this.hasPhoto = false,
    this.requiresCurrentData = false,
    this.requiresLocalHistory = false,
    this.structuredOperationId,
  });

  final bool hasPhoto;
  final bool requiresCurrentData;
  final bool requiresLocalHistory;
  final String? structuredOperationId;
}

class ModeResolutionRequest {
  const ModeResolutionRequest({
    required this.turnId,
    required this.preference,
    required this.profile,
    required this.permissions,
  });

  final String turnId;
  final ModePreference preference;
  final TurnRequestProfile profile;
  final ExecutionPermissions permissions;
}

/// A physical site at which an operation implementation can execute.
enum ExecutionSite { local, cloud }

/// The coordinator that owns a turn's lifecycle.
enum TurnCoordinator { mobile, cloud }

/// Permissions granted for this turn. Mode alone does not grant data consent.
class ExecutionPermissions {
  const ExecutionPermissions({
    this.allowCloudDelegation = false,
    this.shareLocation = false,
    this.shareCropContext = false,
    this.shareImage = false,
  });

  final bool allowCloudDelegation;
  final bool shareLocation;
  final bool shareCropContext;
  final bool shareImage;
}

/// Immutable result of initial mode resolution; fixed for the turn lifetime.
class ResolvedTurn {
  ResolvedTurn({
    required this.turnId,
    required this.revision,
    required this.mode,
    required this.coordinator,
    required Set<ExecutionSite> allowedSites,
    required this.permissions,
    required this.policyVersion,
  }) : allowedSites = Set.unmodifiable(allowedSites) {
    if (turnId.isEmpty) throw ArgumentError.value(turnId, 'turnId');
    if (revision < 1) throw ArgumentError.value(revision, 'revision');
    if (policyVersion.isEmpty) {
      throw ArgumentError.value(policyVersion, 'policyVersion');
    }
    final expectedSites = switch (mode) {
      ExecutionMode.mobile => const {ExecutionSite.local},
      ExecutionMode.hybrid => const {ExecutionSite.local, ExecutionSite.cloud},
      ExecutionMode.cloud => const {ExecutionSite.cloud},
    };
    final expectedCoordinator = mode == ExecutionMode.cloud
        ? TurnCoordinator.cloud
        : TurnCoordinator.mobile;
    if (!this.allowedSites.containsAll(expectedSites) ||
        !expectedSites.containsAll(this.allowedSites) ||
        coordinator != expectedCoordinator) {
      throw ArgumentError(
        'Mode, coordinator, and allowed sites are inconsistent.',
      );
    }
    if (mode == ExecutionMode.hybrid && !permissions.allowCloudDelegation) {
      throw ArgumentError('Hybrid mode requires cloud delegation permission.');
    }
  }

  final String turnId;
  final int revision;
  final ExecutionMode mode;
  final TurnCoordinator coordinator;
  final Set<ExecutionSite> allowedSites;
  final ExecutionPermissions permissions;
  final String policyVersion;
}

sealed class ModeResolutionResult {
  const ModeResolutionResult();
}

class ModeResolved extends ModeResolutionResult {
  const ModeResolved(this.turn);

  final ResolvedTurn turn;
}

class ModeInfeasible extends ModeResolutionResult {
  ModeInfeasible({required List<String> reasons})
    : reasons = List.unmodifiable(reasons);

  final List<String> reasons;
}

class ModeNeedsConsent extends ModeResolutionResult {
  ModeNeedsConsent({required List<ExecutionMode> alternatives})
    : alternatives = List.unmodifiable(alternatives);

  final List<ExecutionMode> alternatives;
}
