import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'budgets.dart';
import 'gate_rejection.dart';
import 'implementation_option.dart';
import 'mode/mode_config.dart';
import 'placement_config.dart';
import 'placement_context.dart';

/// The feasibility gates of methodology A6.2.
///
/// Each gate is a pure function: it returns null when the option passes and a
/// [GateRejection] otherwise. A reading the gate needs but the snapshot lacks
/// never passes; the rejection's detail is [unknownReading].
abstract final class Gates {
  /// Detail of a rejection caused by a missing reading.
  static const String unknownReading = 'unknown_reading';

  /// Availability reason that makes the readiness gate return `model_missing`.
  /// Whoever calls `AgentRegistry.setAvailability` for a missing model uses it.
  static const String reasonModelMissing = 'model_missing';

  /// Availability reason that makes the readiness gate return `pack_missing`.
  static const String reasonPackMissing = 'pack_missing';

  /// Runs the gates in table order and returns the first rejection.
  static GateRejection? firstRejection(
    ImplementationOption option,
    PlacementContext context,
    PlacementConfig config,
  ) {
    final snapshot = context.snapshot;
    final early = modeForbids(option, context.mode) ?? readiness(option);
    if (early != null) return early;
    return switch (option.site) {
      ExecutionSite.local =>
        memory(option, snapshot, config) ??
            thermal(option, snapshot, config) ??
            batteryCritical(option, snapshot, config) ??
            staleEvidence(option, context, config),
      ExecutionSite.cloud =>
        gatewayNotConfigured(option, config) ??
            link(option, snapshot, context.budgets, config) ??
            privacy(option, context.sharing),
    };
  }

  /// A cloud option in a Mobile turn (decision D9).
  static GateRejection? modeForbids(
    ImplementationOption option,
    ExecutionMode mode,
  ) {
    if (option.site == ExecutionSite.cloud && mode == ExecutionMode.mobile) {
      return _reject(option, GateCode.modeForbids, 'mobile_turn');
    }
    return null;
  }

  /// The Registry says the implementation is not ready. A local one whose
  /// reason is [reasonModelMissing] or [reasonPackMissing] gets that code.
  static GateRejection? readiness(ImplementationOption option) {
    final availability = option.availability;
    if (availability.ready) return null;
    final reason = availability.reason;
    if (option.site == ExecutionSite.local) {
      if (reason == reasonModelMissing) {
        return _reject(option, GateCode.modelMissing, reasonModelMissing);
      }
      if (reason == reasonPackMissing) {
        return _reject(option, GateCode.packMissing, reasonPackMissing);
      }
    }
    return _reject(option, GateCode.notReady, reason ?? 'not_ready');
  }

  /// Peak memory plus the margin does not fit in free memory, or free memory is
  /// unknown for a model lane. An unknown peak does not reject by itself.
  static GateRejection? memory(
    ImplementationOption option,
    PlacementSnapshot snapshot,
    PlacementConfig config,
  ) {
    final available = snapshot.availableMemoryBytes;
    if (available == null) {
      return _isModelLane(option)
          ? _reject(option, GateCode.memory, unknownReading)
          : null;
    }
    final peak = option.estimate.peakMemoryBytes;
    if (peak == null) return null;
    if (available < ModeConfig.requiredMemoryBytes(peak, config.memoryMargin)) {
      return _reject(option, GateCode.memory, 'above_available');
    }
    return null;
  }

  /// A model lane while the phone is at the thermal gate or hotter, or while
  /// its heat is unknown.
  static GateRejection? thermal(
    ImplementationOption option,
    PlacementSnapshot snapshot,
    PlacementConfig config,
  ) {
    if (!_isModelLane(option)) return null;
    final level = snapshot.thermal;
    if (level == null) return _reject(option, GateCode.thermal, unknownReading);
    if (level.atLeast(config.thermalGate)) {
      return _reject(option, GateCode.thermal, 'at_or_above_gate');
    }
    return null;
  }

  /// The battery is at or below critical and the phone is not charging.
  static GateRejection? batteryCritical(
    ImplementationOption option,
    PlacementSnapshot snapshot,
    PlacementConfig config,
  ) {
    if (snapshot.charging == true) return null;
    final level = snapshot.batteryLevel;
    if (level == null) {
      return _reject(option, GateCode.batteryCritical, unknownReading);
    }
    if (level <= config.batteryCritical) {
      return _reject(option, GateCode.batteryCritical, 'at_or_below_critical');
    }
    return null;
  }

  /// A live-data operation whose evidence is older than its limit and may not
  /// be answered from flagged cached data. An unknown evidence age is treated
  /// as stale, so it rejects unless the operation allows flagged cached data;
  /// then it passes, and [usesCachedEvidence] reports the concession.
  static GateRejection? staleEvidence(
    ImplementationOption option,
    PlacementContext context,
    PlacementConfig config,
  ) {
    final freshness = config
        .operation(context.graph.op(option.taskId))
        .freshness;
    if (freshness == null || freshness.cachedAllowedWithFlag) return null;
    final age = context.evidenceAge[option.taskId];
    if (age == null) {
      return _reject(option, GateCode.staleEvidence, unknownReading);
    }
    if (age > freshness.maxAge) {
      return _reject(option, GateCode.staleEvidence, 'older_than_limit');
    }
    return null;
  }

  /// Whether running [option] answers from cached evidence that is not known
  /// to be fresh: a local option whose operation allows flagged cached data
  /// and whose evidence is older than its limit or of unknown age. The plan
  /// records this as a `cached_evidence` concession (methodology A6.4, A6.9).
  static bool usesCachedEvidence(
    ImplementationOption option,
    PlacementContext context,
    PlacementConfig config,
  ) {
    if (option.site != ExecutionSite.local) return false;
    final freshness = config
        .operation(context.graph.op(option.taskId))
        .freshness;
    if (freshness == null || !freshness.cachedAllowedWithFlag) return false;
    final age = context.evidenceAge[option.taskId];
    return age == null || age > freshness.maxAge;
  }

  /// A cloud option while no Cloud Gateway is configured.
  static GateRejection? gatewayNotConfigured(
    ImplementationOption option,
    PlacementConfig config,
  ) {
    if (config.gatewayConfigured) return null;
    return _reject(option, GateCode.gatewayNotConfigured, 'not_configured');
  }

  /// The link cannot carry a cloud call: down, recovering or unknown; too slow;
  /// too unreliable. The round-trip and failure-rate limits apply to an up and
  /// to a degraded link alike. A degraded link must also have room before the
  /// deadline for the option's p90 latency.
  static GateRejection? link(
    ImplementationOption option,
    PlacementSnapshot snapshot,
    Budgets budgets,
    PlacementConfig config,
  ) {
    final state = snapshot.link;
    if (state == null) {
      return _reject(option, GateCode.linkDown, unknownReading);
    }
    if (state == LinkState.down || state == LinkState.recovering) {
      return _reject(option, GateCode.linkDown, 'not_up');
    }
    final rtt = snapshot.rttMsEwma;
    if (rtt == null) return _reject(option, GateCode.linkSlow, unknownReading);
    if (rtt > config.rttLimitMs) {
      return _reject(option, GateCode.linkSlow, 'above_limit');
    }
    final failures = snapshot.failureRateEwma;
    if (failures == null) {
      return _reject(option, GateCode.linkUnreliable, unknownReading);
    }
    if (failures > config.failureLimit) {
      return _reject(option, GateCode.linkUnreliable, 'above_limit');
    }
    if (state == LinkState.degraded) {
      final remaining = budgets.remainingDeadlineMs;
      final p90 = option.estimate.p90LatencyMs;
      if (remaining == null || p90 == null) {
        return _reject(option, GateCode.linkSlow, 'degraded_unverified');
      }
      if (p90 > remaining) {
        return _reject(option, GateCode.linkSlow, 'degraded_deadline');
      }
    }
    return null;
  }

  /// A cloud option that would send data the sharing policy forbids.
  static GateRejection? privacy(
    ImplementationOption option,
    SharingPolicy sharing,
  ) {
    for (final data
        in option.sensitiveData.toList()
          ..sort((a, b) => a.index.compareTo(b.index))) {
      if (!data.allowedBy(sharing)) {
        return _reject(option, GateCode.privacy, data.wireName);
      }
    }
    return null;
  }

  static bool _isModelLane(ImplementationOption option) =>
      option.lane == ExecutionLane.slm || option.lane == ExecutionLane.vision;

  static GateRejection _reject(
    ImplementationOption option,
    GateCode gate,
    String detail,
  ) => GateRejection(implId: option.implId, gate: gate, detail: detail);
}
