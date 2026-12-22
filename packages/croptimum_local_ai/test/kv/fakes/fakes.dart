import 'dart:async';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart'
    show
        MemoryState,
        ResourceChange,
        ResourceMonitor,
        ResourceReading,
        ResourceSignal,
        ResourceSnapshot;

/// Monitor whose clock and memory readings are set by the test.
final class FakeMonitor implements ResourceMonitor {
  FakeMonitor({MemoryState? memory, Duration? observedAt}) {
    if (memory != null) set(memory, at: observedAt ?? Duration.zero);
  }

  final _changes = StreamController<ResourceChange>.broadcast(sync: true);
  ResourceSnapshot _snapshot = ResourceSnapshot();
  int refreshes = 0;
  MemoryState? refreshTo;
  Duration clock = Duration.zero;

  @override
  Duration get now => clock;
  @override
  ResourceSnapshot get latest => _snapshot;
  @override
  Stream<ResourceChange> get changes => _changes.stream;

  void set(MemoryState? memory, {Duration? at, bool notify = false}) {
    _snapshot = ResourceSnapshot(
      sequence: _snapshot.sequence + 1,
      readings: {
        ResourceSignal.memory: ResourceReading<Object>(
          memory as Object?,
          at ?? clock,
        ),
      },
    );
    if (notify) _changes.add(ResourceChange(_snapshot, {ResourceSignal.memory}));
  }

  @override
  Future<ResourceSnapshot> refresh(
    Set<ResourceSignal> signals, {
    Duration maxAge = const Duration(seconds: 15),
  }) async {
    refreshes++;
    if (refreshTo != null) set(refreshTo, at: clock);
    return _snapshot;
  }
}

MemoryState mem(int availableMiB, {bool low = false, int rssMiB = 600}) => (
  availableBytes: availableMiB << 20,
  thresholdBytes: 200 << 20,
  lowMemory: low,
  processRssBytes: rssMiB << 20,
);

/// A fake native runtime that records every call. Token ids are the rendered
/// prompt; the first [fixedLength] tokens are the user-free role prefix.
final class FakeBackend implements SlmBackend, RoleResidencyBackend {
  FakeBackend({
    RoleResidencyCapabilities? capabilities,
    this.fixedLength = 100,
    this.promptLength = 160,
    this.adapters = const {},
  }) : residencyCapabilities =
           capabilities ??
           const RoleResidencyCapabilities(
             sequenceCapacity: 4,
             supportsSequenceCopy: true,
             supportsDiskRestore: true,
             contextTokens: 2048,
             stateVerified: true,
           );

  @override
  final RoleResidencyCapabilities residencyCapabilities;
  final int fixedLength;
  final int promptLength;

  /// Adapter identity per role; may be replaced to simulate another file.
  Map<SlmRole, RoleAdapter> adapters;
  final calls = <String>[];
  final _resident = <SlmRole, KvRoleCheckpoint>{};
  final persisted = <SlmRole, KvRoleCheckpoint>{};
  Completer<void>? hold;
  bool failGenerate = false;
  bool honourPath = true;
  int resets = 0;

  @override
  String compatibilityIdentityFor(SlmRole role) =>
      'model-a:ctx2048:${adapters[role]?.identity ?? 'none'}';
  @override
  int get contextTokens => residencyCapabilities.contextTokens;
  @override
  Set<SlmRole> get residentRoles => _resident.keys.toSet();

  List<int> tokens(SlmRole role, {int? length}) => [
    for (var i = 0; i < (length ?? promptLength); i++)
      i < fixedLength ? role.index * 1000 + i : 50000 + i,
  ];

  /// Seeds a verified persisted checkpoint, as after a first run and restart.
  void persist(SlmRole role) => persisted[role] = KvRoleCheckpoint(
    role: role,
    compatibilityIdentity: compatibilityIdentityFor(role),
    tokenIds: tokens(role).take(fixedLength),
  );

  @override
  Future<void> load(SlmCancellation cancellation) async => calls.add('load');
  @override
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  ) async => SlmPreparedPrompt(
    tokens(request.role),
    fixedPrefixTokens: tokens(request.role).take(fixedLength),
  );

  @override
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  ) => generateWithPath(request, prompt, cancellation, KvExecutionPath.prefill);

  @override
  Future<SlmGeneration> generateWithPath(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
    KvExecutionPath path,
  ) async {
    calls.add('generate:${request.role.name}:${path.name}');
    if (hold != null) await hold!.future;
    if (cancellation.isCancelled) throw StateError('cancelled');
    if (failGenerate) throw StateError('native failure');
    var effective = path;
    if (!honourPath) effective = KvExecutionPath.prefill;
    if (effective == KvExecutionPath.resident &&
        !_resident.containsKey(request.role)) {
      effective = KvExecutionPath.prefill;
    }
    final reused = effective == KvExecutionPath.prefill ? 0 : fixedLength;
    return SlmGeneration(
      output: '{}',
      outputTokens: 2,
      prefill: Duration(milliseconds: (promptLength - reused) * 4),
      checkpointPath: effective.name,
      reusedPromptTokens: reused,
    );
  }

  @override
  Future<KvRoleCheckpoint?> persistedCheckpoint(SlmRole role) async =>
      persisted[role];

  @override
  Future<bool> retainRole(SlmRole role, KvRoleCheckpoint checkpoint) async {
    calls.add('retain:${role.name}');
    _resident[role] = checkpoint;
    persisted.putIfAbsent(role, () => checkpoint);
    return true;
  }

  @override
  Future<void> releaseRole(SlmRole role) async {
    calls.add('release:${role.name}');
    _resident.remove(role);
  }

  @override
  Future<KvMemorySample?> sampleProcessMemory() async => null;

  @override
  Future<void> resetSequence() async {
    resets++;
    calls.add('reset');
  }

  @override
  Future<void> unload() async {
    calls.add('unload');
    _resident.clear();
  }
}

SlmRequest request(SlmRole role, {SlmCancellation? cancellation, int out = 64}) =>
    SlmRequest(
      role: role,
      instructions: 'fixed',
      input: 'user',
      maxOutputTokens: out,
      fixedInstructionPrefix: 'fixed',
      cancellation: cancellation,
    );
