import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Version recorded in every [ResolvedTurn] this builder produces.
const resolvedTurnPolicyVersion = 'mode-v1';

/// Turns the Execution Mode Resolver's [ModeDecision] into the turn ownership
/// the Planner, Plan Validator and Workflow Executor consume.
///
/// The decision itself (which mode, whether the user must agree first, and
/// why) belongs to `ExecutionModeResolver`. This step only fixes what follows
/// from the chosen mode: the coordinator, the allowed execution sites and the
/// data permissions. It reads no clock and never changes the decision.
final class ResolvedTurnBuilder {
  /// Creates a builder that stamps [policyVersion] on each turn.
  const ResolvedTurnBuilder({this.policyVersion = resolvedTurnPolicyVersion});

  /// Policy version recorded on the resolved turn.
  final String policyVersion;

  /// Builds the first revision of [turnId] from [decision].
  ///
  /// - No mode: [ModeInfeasible] carrying the decision's reason codes.
  /// - A mode the user must still agree to: [ModeNeedsConsent]; no turn is
  ///   created until the app asks and resolves again with consent.
  /// - Otherwise: [ModeResolved] with a fixed coordinator and sites.
  ///
  /// Cloud delegation is permitted exactly when the mode is Hybrid or Cloud;
  /// the resolver only picks those modes when the user's settings allow them.
  /// Image and location sharing follow [UserExecutionSettings.sharingPolicy].
  /// Crop-context sharing has no setting yet, so it stays off unless
  /// [shareCropContext] is passed.
  ///
  /// Throws [ArgumentError] for an empty [turnId]: a missing identifier is a
  /// caller bug, not a mode outcome.
  ModeResolutionResult build({
    required String turnId,
    required ModeDecision decision,
    required UserExecutionSettings settings,
    bool shareCropContext = false,
  }) {
    if (turnId.trim().isEmpty) {
      throw ArgumentError.value(turnId, 'turnId', 'must not be empty');
    }
    final mode = decision.mode;
    if (mode == null) {
      return ModeInfeasible(reasons: decision.reasonCodes);
    }
    if (decision.needsConsent) {
      return ModeNeedsConsent(
        alternatives: [mode],
        reasons: decision.reasonCodes,
      );
    }
    final cloudCapable = mode != ExecutionMode.mobile;
    return ModeResolved(
      ResolvedTurn(
        turnId: turnId,
        revision: 1,
        mode: mode,
        coordinator: mode == ExecutionMode.cloud
            ? TurnCoordinator.cloud
            : TurnCoordinator.mobile,
        allowedSites: switch (mode) {
          ExecutionMode.mobile => const {ExecutionSite.local},
          ExecutionMode.hybrid => const {
            ExecutionSite.local,
            ExecutionSite.cloud,
          },
          ExecutionMode.cloud => const {ExecutionSite.cloud},
        },
        permissions: ExecutionPermissions(
          allowCloudDelegation: cloudCapable,
          shareImage: cloudCapable && settings.sharingPolicy.allowPhotoUpload,
          shareLocation: cloudCapable && settings.sharingPolicy.allowLocation,
          shareCropContext: cloudCapable && shareCropContext,
        ),
        policyVersion: policyVersion,
      ),
    );
  }
}
