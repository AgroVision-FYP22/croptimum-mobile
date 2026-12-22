import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../slm/slm_backend.dart';
import 'role_kv_policy.dart';

/// What a native adapter can really do. The host never infers capability from
/// the model name or from probe results; an adapter must report it.
///
/// Three quantities are deliberately separate:
///  * logical slots: sequence ids and context tokens occupied by role states;
///  * arena allocation: the context memory the runtime reserved at load;
///  * process memory: measured PSS/RSS, reported only by [KvMemorySample].
/// Freeing a slot never implies that process memory fell.
final class RoleResidencyCapabilities {
  const RoleResidencyCapabilities({
    required this.sequenceCapacity,
    required this.supportsSequenceCopy,
    required this.supportsDiskRestore,
    required this.contextTokens,
    this.contextResizable = false,
    this.stateVerified = false,
    this.unsupportedReason,
    this.adapterBytes = 0,
  });

  /// No coexistence of role states: the known-good single-sequence path.
  const RoleResidencyCapabilities.single({
    required int contextTokens,
    bool supportsDiskRestore = true,
    String reason = 'single_sequence_context',
  }) : this(
         sequenceCapacity: 1,
         supportsSequenceCopy: false,
         supportsDiskRestore: supportsDiskRestore,
         contextTokens: contextTokens,
         unsupportedReason: reason,
       );

  /// Sequence ids in the allocated context, including the working sequence.
  final int sequenceCapacity;
  final bool supportsSequenceCopy;
  final bool supportsDiskRestore;

  /// Actual allocated context capacity, shared by all sequences.
  final int contextTokens;
  final bool contextResizable;

  /// True only after the pinned runtime was shown to preserve the complete
  /// model state and reproduce full-prefill output when a sequence is copied.
  final bool stateVerified;
  final String? unsupportedReason;

  /// Memory of the role adapters loaded with the model. It is held for as long
  /// as the model is, whichever adapter is applied.
  final int adapterBytes;

  /// Inactive role states that can stay resident next to the working sequence.
  int get residentSlots => supportsResidency ? sequenceCapacity - 1 : 0;

  bool get supportsResidency =>
      sequenceCapacity >= 2 && supportsSequenceCopy && stateVerified;

  String get residencyBlocker =>
      supportsResidency
          ? 'none'
          : unsupportedReason ??
                (!stateVerified
                    ? 'state_copy_not_verified'
                    : !supportsSequenceCopy
                    ? 'sequence_copy_unsupported'
                    : 'insufficient_sequences');
}

/// A point-in-time process memory measurement (KiB, as the platform reports).
final class KvMemorySample {
  const KvMemorySample({
    required this.takenAt,
    this.pssKiB,
    this.rssKiB,
    this.rssHighWaterKiB,
    this.anonymousKiB,
    this.fileKiB,
    this.swapKiB,
  });

  final Duration takenAt;
  final int? pssKiB;
  final int? rssKiB;
  final int? rssHighWaterKiB;
  final int? anonymousKiB;
  final int? fileKiB;
  final int? swapKiB;
}

/// Optional extension of [SlmBackend]. Adapters that cannot hold several role
/// states implement it with [RoleResidencyCapabilities.single], or not at all.
/// All calls run on the host's serialized worker, never during generation.
abstract interface class RoleResidencyBackend {
  RoleResidencyCapabilities get residencyCapabilities;

  /// Model, tokenizer, template, runtime, context and [role] adapter identity.
  /// A checkpoint or resident state is reusable only when this matches exactly.
  String compatibilityIdentityFor(SlmRole role);

  /// Roles whose user-free prefix state currently occupies a logical slot.
  Set<SlmRole> get residentRoles;

  /// Metadata of a persisted fixed prefix that passed its integrity check, or
  /// null. Byte-level validation still happens during the native restore.
  Future<KvRoleCheckpoint?> persistedCheckpoint(SlmRole role);

  /// Generate along [path]. A resident or restore path that cannot be honoured
  /// must fail or report the fallback in [SlmGeneration.checkpointPath]; it is
  /// never reported as a hit. The working sequence is removed afterwards by
  /// [SlmBackend.resetSequence], leaving resident sources unchanged.
  Future<SlmGeneration> generateWithPath(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
    KvExecutionPath path,
  );

  /// Keep the just-used role prefix resident (copy-out of the working state).
  Future<bool> retainRole(SlmRole role, KvRoleCheckpoint checkpoint);

  /// Logical eviction of one inactive role. Never touches the working state.
  Future<void> releaseRole(SlmRole role);

  /// Null when the platform exposes no measurement.
  Future<KvMemorySample?> sampleProcessMemory();
}
