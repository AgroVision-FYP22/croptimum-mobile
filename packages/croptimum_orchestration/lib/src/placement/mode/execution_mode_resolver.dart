import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'mode_config.dart';
import 'planning_capability.dart';
import 'reason_codes.dart';
import 'request_profile.dart';

/// Chooses Mobile, Hybrid or Cloud before planning (methodology A5, B3
/// Algorithm 1).
///
/// A pure function of its arguments: no I/O, no clock, no language model.
/// Unknown snapshot readings never satisfy a check that needs them.
final class ExecutionModeResolver {
  /// Creates a resolver that applies [config].
  ExecutionModeResolver(this.config);

  /// The limits applied.
  final ModeConfig config;

  /// Decides the mode for one turn.
  ///
  /// [planning] says what the phone can do about planning. [energyAllowanceMj]
  /// is the energy the phone may spend now; null means no allowance is known,
  /// so planning is never judged too costly by energy.
  ModeDecision resolve(
    RequestProfile profile,
    UserExecutionSettings settings,
    ResourceSnapshot snapshot, {
    required PlanningCapability planning,
    int? energyAllowanceMj,
  }) {
    final canPlan = _canPlan(profile, snapshot, planning);
    final cloud = _cloud(profile, settings.sharingPolicy, snapshot);
    final modes = {
      ExecutionMode.cloud: cloud,
      ExecutionMode.hybrid: _Check.all([canPlan, cloud]),
      ExecutionMode.mobile: _Check.all([canPlan, _mobileExtras(profile)]),
    };

    final _Choice choice = settings.preference == ModePreference.auto
        ? _chooseAuto(
            modes,
            tooCostly: _planningTooCostly(
              snapshot,
              planning,
              energyAllowanceMj,
            ),
          )
        : _chooseFixed(settings, modes, canPlan: canPlan, cloud: cloud);

    final mode = choice.mode;
    return ModeDecision(
      mode: mode,
      needsConsent:
          mode != null &&
          _isMaterial(settings.preference, mode) &&
          !settings.automaticFallback,
      reasonCodes: _unique(choice.codes),
      capabilityWarnings: [
        if (mode == ExecutionMode.mobile)
          for (final op in profile.cachedDataOps.toList()..sort())
            ModeWarnings.cachedData(op),
      ],
    );
  }

  _Choice _chooseAuto(
    Map<ExecutionMode, _Check> modes, {
    required bool tooCostly,
  }) {
    final hybrid = modes[ExecutionMode.hybrid]!;
    final cloud = modes[ExecutionMode.cloud]!;
    final mobile = modes[ExecutionMode.mobile]!;
    if (hybrid.ok && !tooCostly) {
      return _Choice(ExecutionMode.hybrid, [ReasonCodes.autoHybrid]);
    }
    if (cloud.ok) {
      return _Choice(ExecutionMode.cloud, [
        // Hybrid is only rejected here because planning is too costly, or
        // because the phone cannot plan.
        if (hybrid.ok) ReasonCodes.planningTooCostly else ...hybrid.causes,
        ReasonCodes.autoCloud,
      ]);
    }
    if (mobile.ok) {
      return _Choice(ExecutionMode.mobile, [
        ...hybrid.causes,
        ReasonCodes.autoMobile,
      ]);
    }
    return _Choice(null, [
      ...hybrid.causes,
      ...mobile.causes,
      ReasonCodes.noMode,
    ]);
  }

  _Choice _chooseFixed(
    UserExecutionSettings settings,
    Map<ExecutionMode, _Check> modes, {
    required _Check canPlan,
    required _Check cloud,
  }) {
    final preferred = _modeOf(settings.preference);
    final preferredCheck = modes[preferred]!;
    if (preferredCheck.ok) {
      return _Choice(preferred, [ReasonCodes.prefFeasible]);
    }
    final codes = [...preferredCheck.causes, ReasonCodes.prefInfeasible];
    // The placement README lets a Hybrid preference that fails only because
    // the phone cannot plan move to Cloud before the fallback list is read.
    if (preferred == ExecutionMode.hybrid && !canPlan.ok && cloud.ok) {
      return _Choice(ExecutionMode.cloud, [
        ...codes,
        ReasonCodes.hybridCannotPlanCloud,
      ]);
    }
    for (final fallback in settings.fallbackOrder) {
      final check = modes[fallback]!;
      if (check.ok) {
        return _Choice(fallback, [...codes, ReasonCodes.fallbackUsed]);
      }
      codes.insertAll(codes.length - 1, check.causes);
    }
    return _Choice(null, [...codes, ReasonCodes.noMode]);
  }

  _Check _canPlan(
    RequestProfile profile,
    ResourceSnapshot snapshot,
    PlanningCapability planning,
  ) {
    if (profile.fastPathEligible) return const _Check(ok: true);
    if (!planning.slmInstalled) {
      return const _Check(
        ok: false,
        causes: [ReasonCodes.cannotPlan, ReasonCodes.cannotPlanSlmMissing],
      );
    }
    // Each failed check adds its detail code, then any unknown reading.
    final details = <String>[];

    final peak = planning.slmPeakBytes;
    final memory = snapshot.availableMemoryBytes;
    if (peak == null) {
      details.add(ReasonCodes.cannotPlanSlmSizeUnknown);
    } else if (memory == null) {
      details
        ..add(ReasonCodes.cannotPlanMemory)
        ..add(ReasonCodes.snapshotUnknown('memory'));
    } else if (memory < _requiredBytes(peak)) {
      details.add(ReasonCodes.cannotPlanMemory);
    }

    final thermal = snapshot.thermal;
    if (thermal == null) {
      details
        ..add(ReasonCodes.cannotPlanThermal)
        ..add(ReasonCodes.snapshotUnknown('thermal'));
    } else if (thermal.atLeast(config.thermalGate)) {
      details.add(ReasonCodes.cannotPlanThermal);
    }

    if (snapshot.charging != true) {
      final battery = snapshot.batteryLevel;
      if (battery == null) {
        details
          ..add(ReasonCodes.cannotPlanBattery)
          ..add(ReasonCodes.snapshotUnknown('battery'));
        if (snapshot.charging == null) {
          details.add(ReasonCodes.snapshotUnknown('charging'));
        }
      } else if (battery <= config.batteryCritical) {
        details.add(ReasonCodes.cannotPlanBattery);
        if (snapshot.charging == null) {
          details.add(ReasonCodes.snapshotUnknown('charging'));
        }
      }
    }

    return details.isEmpty
        ? const _Check(ok: true)
        : _Check(ok: false, causes: [ReasonCodes.cannotPlan, ...details]);
  }

  // Rounding guards against floating-point noise in peak * (1 + margin).
  int _requiredBytes(int peak) =>
      (peak * (1 + config.memoryMargin) - 1e-6).ceil();

  _Check _cloud(
    RequestProfile profile,
    SharingPolicy sharing,
    ResourceSnapshot snapshot,
  ) {
    if (!config.gatewayConfigured) {
      return const _Check(
        ok: false,
        causes: [ReasonCodes.gatewayNotConfigured],
      );
    }
    final causes = <String>[];

    final link = snapshot.link;
    if (link == null) {
      causes.add(ReasonCodes.snapshotUnknown('link'));
    } else if (link != LinkState.up) {
      causes.add(ReasonCodes.linkDown);
    }

    final rtt = snapshot.rttMsEwma;
    if (rtt == null) {
      causes.add(ReasonCodes.snapshotUnknown('rtt'));
    } else if (rtt > config.rttLimitMs) {
      causes.add(ReasonCodes.linkSlow);
    }

    final failures = snapshot.failureRateEwma;
    if (failures == null) {
      causes.add(ReasonCodes.snapshotUnknown('failure_rate'));
    } else if (failures > config.failureLimit) {
      causes.add(ReasonCodes.linkUnreliable);
    }

    final forbidden =
        (profile.hasImage && !sharing.allowPhotoUpload) ||
        (profile.hasPoint && !sharing.allowLocation) ||
        (profile.historyRequested && !sharing.allowHistory);
    if (forbidden) causes.add(ReasonCodes.sharingForbids);

    return _Check(ok: causes.isEmpty, causes: causes);
  }

  _Check _mobileExtras(RequestProfile profile) {
    final causes = [
      if (profile.localCoverage < config.coverageMin) ReasonCodes.lowCoverage,
      if (!profile.cachedDataOps.containsAll(profile.liveDataNeeds))
        ReasonCodes.liveDataUnavailable,
    ];
    return _Check(ok: causes.isEmpty, causes: causes);
  }

  bool _planningTooCostly(
    ResourceSnapshot snapshot,
    PlanningCapability planning,
    int? energyAllowanceMj,
  ) {
    final energy = planning.planningEnergyMj;
    if (energy != null &&
        energyAllowanceMj != null &&
        energy > energyAllowanceMj) {
      return true;
    }
    return snapshot.thermal?.atLeast(config.thermalGate) ?? false;
  }

  /// Mobile to Hybrid or Cloud, and back, changes what leaves the phone or
  /// what the results rest on. Hybrid and Cloud both use the cloud already.
  /// Auto is the user's opt-in to any mode.
  static bool _isMaterial(ModePreference preference, ExecutionMode mode) {
    if (preference == ModePreference.auto) return false;
    final from = _modeOf(preference);
    return (from == ExecutionMode.mobile) != (mode == ExecutionMode.mobile);
  }

  static ExecutionMode _modeOf(ModePreference preference) =>
      switch (preference) {
        ModePreference.mobile => ExecutionMode.mobile,
        ModePreference.hybrid => ExecutionMode.hybrid,
        ModePreference.cloud => ExecutionMode.cloud,
        ModePreference.auto => throw ArgumentError('auto is not a mode'),
      };

  static List<String> _unique(List<String> codes) => [
    ...{...codes},
  ];
}

/// Whether one mode is feasible, and if not, why.
final class _Check {
  const _Check({required this.ok, this.causes = const []});

  /// Feasible only if every part is.
  factory _Check.all(List<_Check> parts) => _Check(
    ok: parts.every((part) => part.ok),
    causes: [for (final part in parts) ...part.causes],
  );

  final bool ok;
  final List<String> causes;
}

/// The mode chosen, if any, with the codes that explain it.
final class _Choice {
  const _Choice(this.mode, this.codes);

  final ExecutionMode? mode;
  final List<String> codes;
}
