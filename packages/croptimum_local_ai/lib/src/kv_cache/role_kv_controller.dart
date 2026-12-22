import 'dart:async';
import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../slm/slm_backend.dart';
import 'kv_events.dart';
import 'kv_ledger.dart';
import 'role_kv_policy.dart';
import 'role_residency_backend.dart';

/// Declared cache policy of one experimental arm. Arms share the host, prompt
/// rendering, model and integrity checks and differ only in this policy.
enum KvPolicyMode { fullPrefill, allResident, fixedOnDemand, fixedBudget, adaptive }

/// Provisional latency model. Defaults are placeholders replaced by measured
/// values from [RoleKvController.observe]; they are not tuned results.
final class KvCostModel {
  KvCostModel({
    this.prefillPerToken = const Duration(milliseconds: 4),
    this.restoreFixed = const Duration(milliseconds: 40),
    this.restorePerToken = const Duration(microseconds: 300),
    this.copyFixed = const Duration(milliseconds: 5),
  });

  Duration prefillPerToken;
  final Duration restoreFixed;
  final Duration restorePerToken;
  final Duration copyFixed;

  Duration prefill(int tokens) => prefillPerToken * max(0, tokens);

  /// Restore plus prefill of the remaining tokens.
  Duration restore(int total, int prefix) =>
      restoreFixed + restorePerToken * prefix + prefill(total - prefix);

  Duration resident(int total, int prefix) =>
      copyFixed + prefill(total - prefix);

  /// Blend a measured per-token prefill time (exponential average).
  void observePrefill(int tokens, Duration elapsed) {
    if (tokens < 16 || elapsed <= Duration.zero) return;
    final measured = elapsed.inMicroseconds / tokens;
    final next = 0.7 * prefillPerToken.inMicroseconds + 0.3 * measured;
    prefillPerToken = Duration(microseconds: max(1, next.round()));
  }
}

final class KvControllerConfig {
  const KvControllerConfig({
    this.budget = const KvBudgetConfig(),
    this.fixedBudgetSlots = 1,
    this.recencyHalfLifeCalls = 3,
    this.checkpointBytesPerToken = 0,
  });

  final KvBudgetConfig budget;

  /// Resident-slot allowance of the fixed-budget arm (LRU).
  final int fixedBudgetSlots;

  /// Provisional recency estimate used when no workflow forecast is supplied.
  final double recencyHalfLifeCalls;

  /// Estimated logical bytes of KV per resident token for ranking only.
  final int checkpointBytesPerToken;
}

/// The decision for one dispatch, executed by the host on its worker.
final class KvDispatchPlan {
  const KvDispatchPlan({
    required this.runId,
    required this.path,
    required this.reason,
    this.evict = const [],
    this.retainAfter = false,
  });

  final String runId;
  final KvExecutionPath path;
  final String reason;

  /// Inactive roles to release before running, to make room.
  final List<SlmRole> evict;

  /// Keep this role's fixed prefix resident after the call, if still allowed.
  final bool retainAfter;

  bool get isFailure => path == KvExecutionPath.unavailable;
}

/// Decides cache paths and retention. It performs no native work itself: the
/// host applies [KvDispatchPlan]s and [reevaluate] results on its serialized
/// worker. The Resource Monitor is only read; its notifications mark the
/// controller dirty and never evict anything by themselves.
final class RoleKvController {
  RoleKvController({
    required this.mode,
    required this.backend,
    required this.monitor,
    this.config = const KvControllerConfig(),
    this.policy = const RoleKvPolicy(),
    KvCostModel? costs,
    this._sink,
  }) : costs = costs ?? KvCostModel();

  final KvPolicyMode mode;
  final RoleResidencyBackend backend;
  final ResourceMonitor monitor;
  final KvControllerConfig config;
  final RoleKvPolicy policy;
  final KvCostModel costs;
  final KvEventSink? _sink;

  /// Set by the host; the controller never acts while a job is active.
  bool Function() isBusy = () => false;

  /// Called (coalesced) when idle and the memory situation changed.
  void Function()? requestReevaluation;

  final _resident = <SlmRole, KvRoleCheckpoint>{};
  final _lastUse = <SlmRole, int>{};
  StreamSubscription<ResourceChange>? _subscription;
  bool _dirty = false;
  bool _notified = false;
  int _callCounter = 0;
  int _runCounter = 0;
  Duration? _releasedAt;
  Duration? _loadedAt;
  KvPressure _lastPressure = KvPressure.unknown;
  Set<SlmRole> _expectedNext = const {};

  Set<SlmRole> get residentRoles => Set.unmodifiable(_resident.keys);
  bool get needsReevaluation => _dirty;
  String get _modeName => mode.name;

  /// Workflow stage hint (known next roles). Without it a recency estimate is
  /// used. Only information available now may be passed.
  void hintNextRoles(Set<SlmRole> roles) => _expectedNext = Set.of(roles);

  void start() {
    _subscription ??= monitor.changes.listen((change) {
      if (!change.signals.contains(ResourceSignal.memory)) return;
      _dirty = true;
      if (_notified) return; // coalesce duplicate notifications
      _notified = true;
      scheduleMicrotask(() {
        _notified = false;
        if (!isBusy()) requestReevaluation?.call();
      });
    });
    _emit(
      'capability',
      fields: {
        'residencySupported': backend.residencyCapabilities.supportsResidency,
        'blocker': backend.residencyCapabilities.residencyBlocker,
        'sequenceCapacity': backend.residencyCapabilities.sequenceCapacity,
        'contextTokens': backend.residencyCapabilities.contextTokens,
        'contextResizable': backend.residencyCapabilities.contextResizable,
      },
    );
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  /// Called by the host after each model load.
  void modelLoaded() => _loadedAt = monitor.now;

  /// Adapter memory that [reading] cannot show yet, because it was taken before
  /// the adapters were loaded. A later reading already includes them.
  int _uncountedAdapterBytes(Duration? observedAt) {
    final loadedAt = _loadedAt;
    return loadedAt != null && observedAt != null && observedAt <= loadedAt
        ? backend.residencyCapabilities.adapterBytes
        : 0;
  }

  Future<KvBudget> _budget() async {
    var snapshot = monitor.latest;
    if (!snapshot.memory.wasSampledWithin(
      monitor.now,
      config.budget.maxReadingAge,
    )) {
      try {
        snapshot = await monitor.refresh({
          ResourceSignal.memory,
        }, maxAge: config.budget.maxReadingAge);
      } on Object {
        // A failed refresh leaves the stale reading, which admits nothing.
      }
    }
    return computeKvBudget(
      reading: snapshot.memory,
      now: monitor.now,
      config: config.budget,
      committedBytes: _uncountedAdapterBytes(snapshot.memory.observedAt),
    );
  }

  /// Choose the path for an actual dispatch of [role].
  Future<KvDispatchPlan> planDispatch({
    required SlmRole role,
    required SlmPreparedPrompt prompt,
    required int maxOutputTokens,
    required String compatibilityIdentity,
  }) async {
    final started = Stopwatch()..start();
    final runId = 'r${++_runCounter}';
    final caps = backend.residencyCapabilities;
    final tokens = prompt.tokenIds;
    final prefix = prompt.fixedPrefixTokens;
    final need = tokens.length + maxOutputTokens;
    final budget = await _budget();

    KvDispatchPlan plan;
    if (need > caps.contextTokens) {
      plan = KvDispatchPlan(
        runId: runId,
        path: KvExecutionPath.unavailable,
        reason: 'context_overflow',
      );
    } else if (mode == KvPolicyMode.fullPrefill || prefix.isEmpty) {
      plan = KvDispatchPlan(
        runId: runId,
        path: KvExecutionPath.prefill,
        reason: mode == KvPolicyMode.fullPrefill
            ? 'mode_full_prefill'
            : 'no_fixed_prefix',
      );
    } else {
      plan = await _planCached(
        runId, role, prompt, need, compatibilityIdentity, budget, caps);
    }
    started.stop();
    _emit(
      'dispatch',
      runId: runId,
      role: role,
      path: plan.path,
      reason: plan.reason,
      fields: {
        'promptTokens': tokens.length,
        'fixedPrefixTokens': prefix.length,
        'maxOutputTokens': maxOutputTokens,
        'residentRoles': _names(_resident.keys),
        'occupiedSlots': _resident.length,
        'residentSlots': caps.residentSlots,
        'contextTokens': caps.contextTokens,
        'budgetBasis': budget.basis.name,
        'pressure': budget.pressure.name,
        'estimatedFreeBytes': budget.freeBytes,
        if (caps.adapterBytes > 0) 'adapterBytes': caps.adapterBytes,
        'evict': _names(plan.evict),
        'controllerUs': started.elapsedMicroseconds,
      },
    );
    return plan;
  }

  Future<KvDispatchPlan> _planCached(
    String runId,
    SlmRole role,
    SlmPreparedPrompt prompt,
    int need,
    String identity,
    KvBudget budget,
    RoleResidencyCapabilities caps,
  ) async {
    final total = prompt.tokenIds.length;
    final prefixLength = prompt.fixedPrefixTokens.length;
    final residency = mode != KvPolicyMode.fixedOnDemand;
    final resident = residency ? _resident[role] : null;
    final disk = caps.supportsDiskRestore
        ? await backend.persistedCheckpoint(role)
        : null;

    // Logical ledger: each resident prefix and the working sequence are
    // charged in full (the prefix is double counted, which is conservative).
    final evict = <SlmRole>[];
    var residentTokens = _resident.values.fold<int>(
      0,
      (sum, c) => sum + c.tokenIds.length,
    );
    final others = _resident.keys.where((r) => r != role).toList()
      ..sort((a, b) => (_lastUse[a] ?? 0).compareTo(_lastUse[b] ?? 0));
    while (residentTokens + need > caps.contextTokens && others.isNotEmpty) {
      final victim = others.removeAt(0);
      evict.add(victim);
      residentTokens -= _resident[victim]!.tokenIds.length;
    }
    final logicallyFits = residentTokens + need <= caps.contextTokens;
    final prefillCost = (
      latency: costs.prefill(total),
      additionalPeakBytes: 0,
      additionalSlots: 0,
    );

    final canResident =
        resident != null &&
        caps.supportsResidency &&
        logicallyFits &&
        (mode != KvPolicyMode.adaptive ||
            budget.pressure != KvPressure.unknown);
    final residentCost = canResident
        ? (
            latency: costs.resident(total, prefixLength),
            additionalPeakBytes: 0,
            additionalSlots: 0,
          )
        : null;
    final restoreCost = disk == null
        ? null
        : (
            latency: costs.restore(total, prefixLength),
            additionalPeakBytes: config.budget.restoreStagingBytes,
            additionalSlots: 0,
          );

    final adaptive = mode == KvPolicyMode.adaptive;
    final bytes = adaptive ? budget.freeBytes : 1 << 62;
    final chosen = policy.chooseAtDispatch(
      role: role,
      compatibilityIdentity: identity,
      promptTokens: prompt.tokenIds,
      availableBytes: bytes,
      availableSlots: logicallyFits ? 1 << 20 : 0,
      prefill: logicallyFits ? prefillCost : null,
      residentCheckpoint: resident,
      resident: residentCost,
      diskCheckpoint: disk,
      restore: logicallyFits ? restoreCost : null,
    );

    final retain = _retainAfter(role, caps, budget, prefixLength);
    String reason;
    switch (chosen) {
      case KvExecutionPath.resident:
        reason = 'resident_compatible';
      case KvExecutionPath.restore:
        reason = resident == null
            ? (caps.supportsResidency ? 'restore_not_resident' : 'restore_${caps.residencyBlocker}')
            : 'restore_cheaper_than_resident';
      case KvExecutionPath.prefill:
        reason = disk == null && resident == null
            ? 'no_compatible_checkpoint'
            : 'prefill_cheapest_or_unqualified';
      case KvExecutionPath.unavailable:
        reason = !logicallyFits
            ? 'logical_capacity_exhausted'
            : 'no_path_within_budget:${budget.reason}';
    }
    if (mode == KvPolicyMode.allResident && !caps.supportsResidency) {
      _emit(
        'infeasible',
        runId: runId,
        role: role,
        reason: 'all_resident_${caps.residencyBlocker}',
      );
      reason = 'all_resident_infeasible:$reason';
    }
    return KvDispatchPlan(
      runId: runId,
      path: chosen,
      reason: reason,
      evict: chosen == KvExecutionPath.unavailable ? const [] : evict,
      retainAfter: retain && chosen != KvExecutionPath.unavailable,
    );
  }

  bool _retainAfter(
    SlmRole role,
    RoleResidencyCapabilities caps,
    KvBudget budget,
    int prefixLength,
  ) {
    if (!caps.supportsResidency || prefixLength == 0) return false;
    switch (mode) {
      case KvPolicyMode.fullPrefill:
      case KvPolicyMode.fixedOnDemand:
        return false;
      case KvPolicyMode.allResident:
        return _resident.containsKey(role) ||
            _resident.length < caps.residentSlots;
      case KvPolicyMode.fixedBudget:
        return config.fixedBudgetSlots > 0;
      case KvPolicyMode.adaptive:
        return _mayRetain(budget);
    }
  }

  bool _mayRetain(KvBudget budget) {
    if (budget.pressure != KvPressure.normal) return false;
    final released = _releasedAt;
    return released == null ||
        monitor.now - released >= config.budget.hysteresis;
  }

  /// Record a finished attempt and update residency bookkeeping. Call after
  /// the host cleaned the working sequence. [retained] is the backend result.
  void observe({
    required KvDispatchPlan plan,
    required SlmRole role,
    required SlmResult result,
    KvRoleCheckpoint? checkpoint,
    bool retained = false,
  }) {
    _callCounter++;
    final m = result.metrics;
    final ok = result is SlmSuccess;
    if (ok) {
      _lastUse[role] = _callCounter;
      if (retained && checkpoint != null) _resident[role] = checkpoint;
      final reused = m.reusedPromptTokens ?? 0;
      final prompt = m.promptTokens;
      if (m.prefill != null && prompt != null && reused < prompt) {
        costs.observePrefill(prompt - reused, m.prefill!);
      }
    } else {
      // A failed attempt keeps only states the backend still reports.
      _resident.removeWhere((r, _) => !backend.residentRoles.contains(r));
    }
    final reused = m.reusedPromptTokens ?? 0;
    final hit = ok && reused > 0 && plan.path != KvExecutionPath.prefill;
    _emit(
      'outcome',
      runId: plan.runId,
      role: role,
      path: plan.path,
      reason: ok ? plan.reason : (result as SlmFailure).reason.name,
      fields: {
        'success': ok,
        'hit': hit,
        'backendPath': m.checkpointPath,
        'reusedTokens': reused,
        'promptTokens': m.promptTokens,
        'outputTokens': m.outputTokens,
        'prefillUs': m.prefill?.inMicroseconds,
        'decodeUs': m.decode?.inMicroseconds,
        'ttftUs': m.timeToFirstToken?.inMicroseconds,
        'cachePrepUs': m.checkpointTime?.inMicroseconds,
        'elapsedUs': m.elapsed.inMicroseconds,
        'residentRoles': _names(_resident.keys),
        'occupiedSlots': _resident.length,
      },
    );
  }

  /// Release inactive states when memory pressure requires it, at a safe
  /// boundary. Returns the roles that the host must release natively.
  Future<List<SlmRole>> reevaluate() async {
    _dirty = false;
    if (isBusy() || _resident.isEmpty) return const [];
    if (mode == KvPolicyMode.fixedBudget) {
      final allowed = min(
        config.fixedBudgetSlots,
        backend.residencyCapabilities.residentSlots,
      );
      final byAge = _resident.keys.toList()
        ..sort((a, b) => (_lastUse[a] ?? 0).compareTo(_lastUse[b] ?? 0));
      final drop = byAge.take(max(0, byAge.length - allowed)).toList();
      drop.forEach(_resident.remove);
      return drop;
    }
    if (mode != KvPolicyMode.adaptive) return const [];
    final budget = await _budget();
    final pressureChanged = budget.pressure != _lastPressure;
    _lastPressure = budget.pressure;
    final release = <SlmRole>[];
    if (!_mayRetain(budget) && budget.pressure != KvPressure.normal) {
      release.addAll(_resident.keys);
    } else {
      final entries = [
        for (final entry in _resident.entries)
          KvInactivePrefix(
            checkpoint: entry.value,
            bytes: max(1, entry.value.tokenIds.length *
                max(1, config.checkpointBytesPerToken)),
            slots: 1,
            reuseProbability: _reuseProbability(entry.key),
            avoidedLatency: costs.prefill(entry.value.tokenIds.length) -
                costs.copyFixed,
            lastUseSequence: _lastUse[entry.key] ?? 0,
          ),
      ];
      final keep = policy
          .selectResident(
            inactive: entries,
            byteAllowance: 1 << 62,
            slotAllowance: backend.residencyCapabilities.residentSlots,
          )
          .map((e) => e.checkpoint.role)
          .toSet();
      release.addAll(_resident.keys.where((r) => !keep.contains(r)));
    }
    for (final role in release) {
      _resident.remove(role);
    }
    if (release.isNotEmpty) _releasedAt = monitor.now;
    if (release.isNotEmpty || pressureChanged) {
      _emit(
        'retention',
        reason: release.isEmpty ? 'unchanged' : 'released:${budget.reason}',
        fields: {
          'released': _names(release),
          'residentRoles': _names(_resident.keys),
          'pressure': budget.pressure.name,
          'budgetBasis': budget.basis.name,
          'estimatedFreeBytes': budget.freeBytes,
          'logicalOnly': !backend.residencyCapabilities.contextResizable,
        },
      );
    }
    return release;
  }

  /// Provisional demand estimate. A supplied next-role hint dominates; with no
  /// hint, a recency decay is used and no workflow forecast is invented.
  double _reuseProbability(SlmRole role) {
    if (_expectedNext.contains(role)) return 0.9;
    if (_expectedNext.isNotEmpty) return 0.05;
    final age = _callCounter - (_lastUse[role] ?? 0);
    final p = 0.6 * pow(0.5, age / config.recencyHalfLifeCalls);
    return p.clamp(0.01, 0.6).toDouble();
  }

  /// Backend released these roles after an explicit failure or reset.
  void forget(Iterable<SlmRole> roles) => roles.forEach(_resident.remove);

  /// Drop bookkeeping for roles the backend no longer holds, for example after
  /// a resident path that fell back to prefill and discarded its source.
  void reconcile(Set<SlmRole> held) =>
      _resident.removeWhere((role, _) => !held.contains(role));

  List<String> _names(Iterable<SlmRole> roles) =>
      roles.map((r) => r.name).toList()..sort();

  void _emit(
    String kind, {
    String? runId,
    SlmRole? role,
    KvExecutionPath? path,
    String? reason,
    Map<String, Object?> fields = const {},
  }) => _sink?.add(
    KvEvent(
      kind: kind,
      at: monitor.now,
      mode: _modeName,
      runId: runId,
      role: role,
      path: path,
      reason: reason,
      fields: fields,
    ),
  );
}
