import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';

enum KvExecutionPath { resident, restore, prefill, unavailable }

/// Metadata for a fixed, user-free checkpoint. The adapter supplies a
/// compatibility identity covering its model, template, and runtime settings.
final class KvRoleCheckpoint {
  KvRoleCheckpoint({
    required this.role,
    required this.compatibilityIdentity,
    required Iterable<int> tokenIds,
  }) : tokenIds = List.unmodifiable(tokenIds);

  final SlmRole role;
  final String compatibilityIdentity;
  final List<int> tokenIds;

  bool matches({
    required SlmRole requestedRole,
    required String identity,
    required List<int> promptTokens,
  }) {
    if (role != requestedRole ||
        compatibilityIdentity.isEmpty ||
        compatibilityIdentity != identity ||
        tokenIds.isEmpty ||
        tokenIds.length > promptTokens.length) {
      return false;
    }
    for (var index = 0; index < tokenIds.length; index++) {
      if (tokenIds[index] != promptTokens[index]) return false;
    }
    return true;
  }
}

/// Estimates for one path, including the active sequence and transient peak.
typedef KvPathCost = ({
  Duration latency,
  int additionalPeakBytes,
  int additionalSlots,
});

/// An inactive prefix already resident after an actual call. Capacity costs
/// come from the caller's allocation ledger. Shared capacity is charged once.
final class KvInactivePrefix {
  const KvInactivePrefix({
    required this.checkpoint,
    required this.bytes,
    required this.slots,
    required this.reuseProbability,
    required this.avoidedLatency,
    required this.lastUseSequence,
  });

  final KvRoleCheckpoint checkpoint;
  final int bytes;
  final int slots;
  final double reuseProbability;
  final Duration avoidedLatency;
  final int lastUseSequence;

  double get _priority =>
      reuseProbability * avoidedLatency.inMicroseconds / max(1, bytes);
}

/// A deterministic decision function. The host owns native handles, restore,
/// memory reservations, and release. This policy performs no allocations of KV.
final class RoleKvPolicy {
  const RoleKvPolicy();

  /// Evaluate only after a role has been selected for actual local execution.
  /// Omit costs that the runtime cannot qualify. Restore cost includes the
  /// remaining prefill. Use current capacity after existing commitments.
  KvExecutionPath chooseAtDispatch({
    required SlmRole role,
    required String compatibilityIdentity,
    required List<int> promptTokens,
    required int availableBytes,
    required int availableSlots,
    required KvPathCost? prefill,
    KvRoleCheckpoint? residentCheckpoint,
    KvPathCost? resident,
    KvRoleCheckpoint? diskCheckpoint,
    KvPathCost? restore,
  }) {
    bool fits(KvPathCost? cost) =>
        cost != null &&
        cost.latency >= Duration.zero &&
        cost.additionalPeakBytes >= 0 &&
        cost.additionalPeakBytes <= availableBytes &&
        cost.additionalSlots >= 0 &&
        cost.additionalSlots <= availableSlots;

    bool matches(KvRoleCheckpoint? checkpoint) =>
        checkpoint?.matches(
          requestedRole: role,
          identity: compatibilityIdentity,
          promptTokens: promptTokens,
        ) ??
        false;

    if (fits(resident) && matches(residentCheckpoint)) {
      return KvExecutionPath.resident;
    }
    final canPrefill = fits(prefill);
    if (fits(restore) &&
        matches(diskCheckpoint) &&
        (!canPrefill || restore!.latency < prefill!.latency)) {
      return KvExecutionPath.restore;
    }
    return canPrefill ? KvExecutionPath.prefill : KvExecutionPath.unavailable;
  }

  /// Returns the subset of inactive checkpoints that may remain in memory.
  /// Supply only valid, already-resident candidates. Reserve active and
  /// upcoming work first. A pressure event can set [allowRetention] to false.
  List<KvInactivePrefix> selectResident({
    required Iterable<KvInactivePrefix> inactive,
    required int byteAllowance,
    required int slotAllowance,
    bool allowRetention = true,
  }) {
    if (!allowRetention || byteAllowance < 0 || slotAllowance < 0) {
      return const [];
    }
    final candidates =
        inactive
            .where(
              (entry) =>
                  entry.bytes >= 0 &&
                  entry.slots >= 0 &&
                  entry.reuseProbability > 0 &&
                  entry.reuseProbability <= 1 &&
                  entry.avoidedLatency > Duration.zero,
            )
            .toList()
          ..sort((a, b) {
            final priority = b._priority.compareTo(a._priority);
            if (priority != 0) return priority;
            final recency = b.lastUseSequence.compareTo(a.lastUseSequence);
            return recency != 0
                ? recency
                : a.checkpoint.role.index.compareTo(b.checkpoint.role.index);
          });

    var bytes = byteAllowance;
    var slots = slotAllowance;
    final kept = <KvInactivePrefix>[];
    final roles = <SlmRole>{};
    for (final entry in candidates) {
      if (entry.bytes > bytes ||
          entry.slots > slots ||
          !roles.add(entry.checkpoint.role)) {
        continue;
      }
      kept.add(entry);
      bytes -= entry.bytes;
      slots -= entry.slots;
    }
    return List.unmodifiable(kept);
  }
}
