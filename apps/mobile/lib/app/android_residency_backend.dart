import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';

import 'android_slm_backend.dart';

/// Android adapter for role KV residency. It wraps [AndroidSlmBackend] and adds
/// the optional [RoleResidencyBackend] capability. Prompt rendering, grammar
/// and sampling stay in the wrapped backend, so every cache path decodes the
/// same tokens. The wrapped backend alone keeps the original single-sequence
/// production behaviour; this adapter is only constructed when a policy mode
/// is selected.
///
/// Capabilities come from the native side after [load]. Residency is reported
/// usable only when the native layer holds a verification marker for this exact
/// model/runtime/context identity, written by the debug validation run; the
/// adapter never infers it.
final class AndroidResidencyBackend
    implements SlmBackend, RoleResidencyBackend {
  AndroidResidencyBackend({
    this._inner = const AndroidSlmBackend(),
    this.persistCheckpoints = true,
    Stopwatch? clock,
  }) : _clock = clock ?? (Stopwatch()..start());

  static const _channel = MethodChannel('croptimum/slm');

  final AndroidSlmBackend _inner;

  /// Create disk checkpoints from prefill runs. Off for the full-prefill arm,
  /// which must never read or write checkpoints.
  final bool persistCheckpoints;
  final Stopwatch _clock;

  RoleResidencyCapabilities _capabilities =
      const RoleResidencyCapabilities.single(
        contextTokens: 2048,
        supportsDiskRestore: false,
        reason: 'model_not_loaded',
      );
  String _identity = '';
  Map<SlmRole, String> _identities = const {};
  Set<SlmRole> _resident = {};

  @override
  int get contextTokens => _capabilities.contextTokens;

  @override
  RoleResidencyCapabilities get residencyCapabilities => _capabilities;

  /// The whole configuration, adapters of all roles included. For reports; a
  /// cached state is compared with [compatibilityIdentityFor].
  String get compatibilityIdentity => _identity;

  /// Empty, which matches nothing, until the model is loaded.
  @override
  String compatibilityIdentityFor(SlmRole role) => _identities[role] ?? '';

  @override
  Set<SlmRole> get residentRoles => Set.unmodifiable(_resident);

  @override
  Future<void> load(SlmCancellation cancellation) async {
    await _inner.load(cancellation, residency: true);
    await refreshCapabilities();
  }

  /// Read capabilities, identity and resident roles from the native layer.
  Future<void> refreshCapabilities() async {
    final info = await _channel.invokeMapMethod<String, Object?>(
      'residencyInfo',
    );
    if (info == null) {
      _capabilities = const RoleResidencyCapabilities.single(
        contextTokens: 2048,
        reason: 'native_residency_unavailable',
      );
      return;
    }
    _identity = info['identity'] as String? ?? '';
    final identities = info['identities'];
    _identities = {
      if (identities is Map)
        for (final role in SlmRole.values)
          if (identities[role.name] case final String identity) role: identity,
    };
    final sequences = info['sequenceCapacity'] as int? ?? 1;
    _capabilities = RoleResidencyCapabilities(
      sequenceCapacity: sequences,
      supportsSequenceCopy: info['supportsSequenceCopy'] == true,
      supportsDiskRestore: true,
      contextTokens: info['contextTokens'] as int? ?? 2048,
      stateVerified: info['stateVerified'] == true,
      // Set when the phone had no room for the context that was asked for.
      unsupportedReason:
          info['limitation'] as String? ??
          (sequences < 2 ? 'single_sequence_context' : null),
      adapterBytes: info['adapterBytes'] as int? ?? 0,
    );
    _resident = _roles(info['residentRoles']);
  }

  @override
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  ) => _inner.prepare(request, cancellation);

  /// Without a controller decision the original checkpoint behaviour applies.
  @override
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  ) => _inner.generate(request, prompt, cancellation);

  @override
  Future<SlmGeneration> generateWithPath(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
    KvExecutionPath path,
  ) async {
    final name = switch (path) {
      KvExecutionPath.resident => 'resident',
      KvExecutionPath.restore => 'restore',
      KvExecutionPath.prefill => 'prefill',
      KvExecutionPath.unavailable => throw StateError(
        'An unavailable cache path cannot be executed.',
      ),
    };
    final persist =
        path == KvExecutionPath.prefill &&
        persistCheckpoints &&
        _capabilities.supportsDiskRestore &&
        prompt.fixedPrefixTokens.isNotEmpty;
    final raw = await _inner.generateAt(
      request,
      prompt,
      cancellation,
      path: name,
      persist: persist,
    );
    if (path == KvExecutionPath.resident) await refreshCapabilities();
    return mapGeneration(raw);
  }

  /// Only `restored` and `resident` reuse state. A checkpoint that was just
  /// `created` prefilled the prefix, so that time moves into the prefill
  /// figure and no prompt token counts as reused.
  static SlmGeneration mapGeneration(SlmGeneration raw) {
    final cachePath = raw.checkpointPath;
    final reuses = cachePath == 'restored' || cachePath == 'resident';
    final created = cachePath == 'created';
    return SlmGeneration(
      output: raw.output,
      outputTokens: raw.outputTokens,
      prefill: created && raw.prefill != null
          ? raw.prefill! + (raw.checkpointTime ?? Duration.zero)
          : raw.prefill,
      decode: raw.decode,
      timeToFirstToken: raw.timeToFirstToken,
      peakAppMemoryBytes: raw.peakAppMemoryBytes,
      checkpointPath: cachePath,
      checkpointTime: raw.checkpointTime,
      reusedPromptTokens: reuses ? raw.reusedPromptTokens : 0,
    );
  }

  @override
  Future<KvRoleCheckpoint?> persistedCheckpoint(SlmRole role) async {
    final info = await _channel.invokeMapMethod<String, Object?>(
      'persistedCheckpoint',
      {'role': role.name},
    );
    final tokens = info?['tokens'];
    final identity = info?['identity'];
    if (tokens is! Int32List || tokens.isEmpty || identity is! String) {
      return null;
    }
    return KvRoleCheckpoint(
      role: role,
      compatibilityIdentity: identity,
      tokenIds: tokens,
    );
  }

  @override
  Future<bool> retainRole(SlmRole role, KvRoleCheckpoint checkpoint) async {
    final kept = await _channel.invokeMethod<bool>('retainRole', {
      'role': role.name,
      'tokens': Int32List.fromList(checkpoint.tokenIds),
    });
    await refreshCapabilities();
    return kept == true && _resident.contains(role);
  }

  @override
  Future<void> releaseRole(SlmRole role) async {
    await _channel.invokeMethod<void>('releaseRole', {'role': role.name});
    _resident = {..._resident}..remove(role);
  }

  @override
  Future<KvMemorySample?> sampleProcessMemory() async {
    final values = await _channel.invokeMapMethod<String, Object?>(
      'processMemory',
    );
    if (values == null) return null;
    int? kib(String key) => (values[key] as num?)?.toInt();
    return KvMemorySample(
      takenAt: _clock.elapsed,
      pssKiB: kib('pssKiB'),
      rssKiB: kib('rssKiB'),
      rssHighWaterKiB: kib('rssHighWaterKiB'),
      anonymousKiB: kib('anonymousRssKiB'),
      fileKiB: kib('fileRssKiB'),
      swapKiB: kib('swapKiB'),
    );
  }

  @override
  Future<void> resetSequence() => _inner.resetSequence();

  @override
  Future<void> unload() async {
    await _inner.unload();
    _resident = {};
  }

  static Set<SlmRole> _roles(Object? names) {
    final byName = {for (final role in SlmRole.values) role.name: role};
    return {
      if (names is List)
        for (final name in names) ?byName[name],
    };
  }
}
