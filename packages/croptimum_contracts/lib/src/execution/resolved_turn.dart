import 'execution_site.dart';

// Main's wire enums are the canonical definitions; re-exported for the
// workflow-layer contracts that already import this library.
export 'execution_site.dart';
export 'mode_preference.dart';

import 'execution_mode.dart';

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
    if (mode == ExecutionMode.cloud && !permissions.allowCloudDelegation) {
      throw ArgumentError('Cloud mode requires cloud execution permission.');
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
    : reasons = List.unmodifiable(reasons) {
    if (this.reasons.isEmpty || this.reasons.any((reason) => reason.isEmpty)) {
      throw ArgumentError('An infeasible mode result requires reasons.');
    }
  }

  final List<String> reasons;
}

class ModeNeedsConsent extends ModeResolutionResult {
  ModeNeedsConsent({
    required List<ExecutionMode> alternatives,
    required List<String> reasons,
  }) : alternatives = List.unmodifiable(alternatives),
       reasons = List.unmodifiable(reasons) {
    if (this.alternatives.isEmpty ||
        this.alternatives.toSet().length != this.alternatives.length ||
        this.reasons.isEmpty ||
        this.reasons.any((reason) => reason.isEmpty)) {
      throw ArgumentError('Consent result needs alternatives and reasons.');
    }
  }

  final List<ExecutionMode> alternatives;
  final List<String> reasons;
}
