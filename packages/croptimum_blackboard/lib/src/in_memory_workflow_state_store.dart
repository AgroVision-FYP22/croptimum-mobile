import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Process-local reference implementation of the Blackboard workflow port.
///
/// Each method performs its state change synchronously before completing its
/// Future, so a claim or commit is atomic within one Dart isolate. This class
/// is useful for app composition, deterministic tests and prototyping; state
/// does not survive process restart and it is not a substitute for SQLite.
class InMemoryWorkflowStateStore implements WorkflowStateStore {
  /// [clock] is injectable so retry-time behaviour can be tested
  /// deterministically; it defaults to [DateTime.now].
  InMemoryWorkflowStateStore({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Request and invocation identifiers are tracked per turn (inside
  /// [_StoredTurn]) so memory is bounded by live turns, not process lifetime.
  final Map<String, _StoredTurn> _turns = {};

  @override
  Future<WorkflowSnapshot> start(StartTurnRequest request) async {
    final plan = request.plan;
    final turn = plan.turn;
    if (turn.revision != 1 || turn.coordinator != TurnCoordinator.mobile) {
      throw StateError(
        'A new Blackboard workflow must be phone-owned revision 1.',
      );
    }
    if (_turns.containsKey(turn.turnId)) {
      throw StateError('This turn already has a Blackboard history.');
    }
    final state = _StoredRevision(
      plan: plan,
      deadline: request.deadline,
      locale: request.locale,
      sequence: request.initialSnapshotSequence,
      inputVersions: Map.of(request.initialInputVersions),
      records: {
        for (final task in plan.tasks)
          task.id: _TaskRecord(
            taskId: task.id,
            dependencies: List.of(task.dependencies),
          ),
      },
    );
    _turns[turn.turnId] = _StoredTurn(headRevision: 1, revisions: {1: state});
    return _snapshot(state);
  }

  @override
  Future<WorkflowSnapshot> startRevision(StartRevisionRequest request) async {
    final previousTurn = _turns[request.expectedTurnId];
    if (previousTurn == null ||
        previousTurn.headRevision != request.expectedPreviousRevision) {
      throw StateError('The Blackboard workflow head changed before revision.');
    }
    final previous = previousTurn.revisions[request.expectedPreviousRevision]!;
    final nextPlan = request.nextTurn.plan;
    final nextResolvedTurn = nextPlan.turn;
    if (nextResolvedTurn.turnId != request.expectedTurnId ||
        nextResolvedTurn.revision != request.expectedPreviousRevision + 1 ||
        !_sameTurnOwnership(previous.plan.turn, nextResolvedTurn)) {
      throw StateError('A revision cannot change turn ownership or mode.');
    }
    if (previousTurn.revisions.containsKey(nextResolvedTurn.revision)) {
      throw StateError('This workflow revision already exists.');
    }

    final current = <String, ConsumedInputVersion>{};
    for (final entry in request.currentInputVersions.entries) {
      if (entry.key != entry.value.key) {
        throw StateError('Current input version keys are inconsistent.');
      }
      if (!isTaskOutputVersionKey(entry.key)) current[entry.key] = entry.value;
    }
    for (final entry in request.nextTurn.initialInputVersions.entries) {
      final existing = current[entry.key];
      if (existing != null && !_sameVersion(existing, entry.value)) {
        throw StateError('Revision input versions conflict with turn inputs.');
      }
      current[entry.key] = entry.value;
    }

    for (final entry in request.reusableResults.entries) {
      final taskId = entry.key;
      final result = entry.value;
      final oldTask = _task(previous.plan, taskId);
      final nextTask = _task(nextPlan, taskId);
      final accepted = previous.results[taskId];
      final oldOutputVersion =
          previous.inputVersions[taskOutputVersionKey(taskId)];
      if (accepted == null ||
          accepted.correlation.requestId != result.correlation.requestId ||
          accepted.outputDigest != result.outputDigest ||
          oldOutputVersion == null ||
          oldOutputVersion.digest != result.outputDigest ||
          result.correlation.turnId != request.expectedTurnId ||
          result.correlation.revision > request.expectedPreviousRevision ||
          result.correlation.taskId != taskId ||
          !_sameTaskContract(oldTask, nextTask)) {
        throw StateError(
          'A reuse candidate is not an accepted compatible result.',
        );
      }
      final providedOutput =
          request.currentInputVersions[taskOutputVersionKey(taskId)];
      if (providedOutput != null &&
          !_sameVersion(providedOutput, oldOutputVersion)) {
        throw StateError('A reused task output version has changed.');
      }
      current[oldOutputVersion.key] = oldOutputVersion;
    }
    for (final result in request.reusableResults.values) {
      if (!_readsMatchCurrent(result.reads, current)) {
        throw StateError(
          'A reuse candidate consumed an outdated input version.',
        );
      }
    }

    final records = <String, _TaskRecord>{};
    final results = <String, TaskOutcome>{};
    for (final task in nextPlan.tasks) {
      final result = request.reusableResults[task.id];
      records[task.id] = _TaskRecord(
        taskId: task.id,
        dependencies: List.of(task.dependencies),
        state: result == null
            ? TaskState.pending
            : result.status == TaskResultStatus.partial
            ? TaskState.partial
            : TaskState.succeeded,
        consumedInputs: result?.reads ?? const [],
        activeResultRevision: result?.correlation.revision,
      );
      if (result != null) results[task.id] = result;
    }
    final next = _StoredRevision(
      plan: nextPlan,
      deadline: request.nextTurn.deadline,
      locale: request.nextTurn.locale,
      sequence: request.nextTurn.initialSnapshotSequence,
      inputVersions: current,
      records: records,
      results: results,
    );
    previousTurn.revisions[nextResolvedTurn.revision] = next;
    previousTurn.headRevision = nextResolvedTurn.revision;
    return _snapshot(next);
  }

  @override
  Future<WorkflowSnapshot> readSnapshot(String turnId, int revision) async =>
      _snapshot(_revision(turnId, revision));

  @override
  Future<ClaimTaskAttemptResponse> claimTaskAttempt(
    ClaimTaskAttemptRequest request,
  ) async {
    final correlation = request.correlation;
    final turn = _turns[correlation.turnId];
    final state = turn?.revisions[request.expectedRevision];
    if (state == null ||
        !_isHead(correlation.turnId, request.expectedRevision) ||
        request.expectedRevision != correlation.revision ||
        request.expectedSnapshotSequence != state.sequence) {
      return ClaimTaskAttemptResponse(
        status: ClaimTaskAttemptStatus.stale,
        snapshotSequence: state?.sequence ?? 0,
      );
    }
    final record = state.records[correlation.taskId];
    if (record == null) {
      return _claimNotReady(state, 'Task is not part of this validated plan.');
    }
    if (record.activeAttempt != null) {
      return ClaimTaskAttemptResponse(
        status: ClaimTaskAttemptStatus.alreadyClaimed,
        snapshotSequence: state.sequence,
      );
    }
    final retryAt = record.retryAt;
    if (retryAt != null && _clock().isBefore(retryAt)) {
      return _claimNotReady(state, 'Task retry time has not been reached.');
    }
    if (!_canClaim(record.state) ||
        !_dependenciesAccepted(record, state) ||
        !_taskOutputInputsAvailable(
          _task(state.plan, correlation.taskId),
          state,
        )) {
      return _claimNotReady(state, 'Task prerequisites are not accepted.');
    }
    final task = _task(state.plan, correlation.taskId);
    if (correlation.operationId != task.operationId ||
        correlation.policyVersion != state.plan.turn.policyVersion ||
        !state.plan.turn.allowedSites.contains(correlation.site) ||
        correlation.attempt != record.attemptCount + 1 ||
        turn!.seenRequestIds.contains(correlation.requestId) ||
        turn.seenInvocationIds.contains(correlation.invocationId)) {
      return _claimNotReady(
        state,
        'Attempt identity or execution site is invalid.',
      );
    }
    final expectedReads = _requiredReads(task, state);
    if (expectedReads == null ||
        !_readsEqual(request.inputs, expectedReads) ||
        !_readsMatchCurrent(request.inputs, state.inputVersions)) {
      return _claimNotReady(state, 'Task input versions are missing or stale.');
    }
    record
      ..state = TaskState.dispatching
      ..consumedInputs = List.of(request.inputs)
      ..attemptCount = record.attemptCount + 1
      ..activeAttempt = correlation
      ..retryAt = null
      ..blockedReason = null;
    turn.seenRequestIds.add(correlation.requestId);
    turn.seenInvocationIds.add(correlation.invocationId);
    state.sequence++;
    return ClaimTaskAttemptResponse(
      status: ClaimTaskAttemptStatus.claimed,
      snapshotSequence: state.sequence,
    );
  }

  @override
  Future<WorkflowSnapshot> deferTask(DeferTaskRequest request) async {
    final state = _findRevision(request.turnId, request.expectedRevision);
    if (state == null ||
        !_isHead(request.turnId, request.expectedRevision) ||
        request.expectedSnapshotSequence != state.sequence) {
      return state == null
          ? _throwUnknown(request.turnId, request.expectedRevision)
          : _snapshot(state);
    }
    final record = state.records[request.taskId];
    if (record == null ||
        record.activeAttempt != null ||
        !_isDeferrable(request.state) ||
        _isTerminal(record.state)) {
      return _snapshot(state);
    }
    record
      ..state = request.state
      ..blockedReason = request.reason;
    state.sequence++;
    return _snapshot(state);
  }

  @override
  Future<WorkflowSnapshot> recordTaskFailure(
    RecordTaskFailureRequest request,
  ) async {
    final correlation = request.correlation;
    final state = _findRevision(correlation.turnId, request.expectedRevision);
    if (state == null ||
        !_isHead(correlation.turnId, request.expectedRevision) ||
        request.expectedRevision != correlation.revision ||
        request.expectedSnapshotSequence != state.sequence) {
      return state == null
          ? _throwUnknown(correlation.turnId, request.expectedRevision)
          : _snapshot(state);
    }
    final record = state.records[correlation.taskId];
    if (record == null ||
        record.activeAttempt == null ||
        !_sameCorrelation(record.activeAttempt!, correlation) ||
        (request.retryAt != null && !request.failure.retryable)) {
      return _snapshot(state);
    }
    final nextState = request.retryAt != null
        ? TaskState.waiting
        : request.failure.code == TaskFailureCode.cancelled
        ? TaskState.cancelled
        : request.failure.code == TaskFailureCode.timeout
        ? TaskState.timedOut
        : TaskState.failed;
    record
      ..state = nextState
      ..activeAttempt = null
      ..retryAt = request.retryAt
      ..blockedReason = request.failure.safeDetail ?? request.failure.code.name;
    state.sequence++;
    return _snapshot(state);
  }

  @override
  Future<CommitTaskResultResponse> commitTaskResult(
    CommitTaskResultRequest request,
  ) async {
    final result = request.result;
    final correlation = result.correlation;
    final turn = _turns[correlation.turnId];
    final state = turn?.revisions[request.expectedRevision];
    if (state == null || request.expectedRevision != correlation.revision) {
      return CommitTaskResultResponse(
        status: CommitTaskResultStatus.stale,
        snapshotSequence: state?.sequence ?? 0,
        reason: 'Workflow revision is no longer available.',
      );
    }
    final existing = state.results[correlation.taskId];
    if (existing?.correlation.requestId == correlation.requestId) {
      final sameResult =
          existing!.outputDigest == result.outputDigest &&
          _sameCorrelation(existing.correlation, correlation);
      return CommitTaskResultResponse(
        status: sameResult
            ? CommitTaskResultStatus.duplicate
            : CommitTaskResultStatus.rejected,
        snapshotSequence: state.sequence,
        reason: sameResult
            ? null
            : 'Request ID was reused with different result data.',
      );
    }
    if (turn!.headRevision != request.expectedRevision ||
        state.outcome != null ||
        request.expectedSnapshotSequence != state.sequence) {
      return CommitTaskResultResponse(
        status: CommitTaskResultStatus.stale,
        snapshotSequence: state.sequence,
      );
    }
    final record = state.records[correlation.taskId];
    if (record == null ||
        record.activeAttempt == null ||
        !_sameCorrelation(record.activeAttempt!, correlation) ||
        (result.status != TaskResultStatus.succeeded &&
            result.status != TaskResultStatus.partial) ||
        !_readsEqual(result.reads, record.consumedInputs) ||
        !_readsMatchCurrent(result.reads, state.inputVersions)) {
      return CommitTaskResultResponse(
        status: CommitTaskResultStatus.rejected,
        snapshotSequence: state.sequence,
        reason: 'Result attempt or consumed inputs are no longer valid.',
      );
    }
    final outputKey = taskOutputVersionKey(correlation.taskId);
    final previousOutput = state.inputVersions[outputKey];
    final outputVersion = ConsumedInputVersion(
      key: outputKey,
      version: (previousOutput?.version ?? 0) + 1,
      digest: result.outputDigest!,
    );
    state
      ..results[correlation.taskId] = result
      ..inputVersions[outputKey] = outputVersion
      ..sequence = state.sequence + 1;
    record
      ..state = result.status == TaskResultStatus.partial
          ? TaskState.partial
          : TaskState.succeeded
      ..consumedInputs = List.of(result.reads)
      ..activeResultRevision = correlation.revision
      ..activeAttempt = null
      ..blockedReason = null;
    return CommitTaskResultResponse(
      status: CommitTaskResultStatus.accepted,
      snapshotSequence: state.sequence,
    );
  }

  @override
  Future<CompleteTurnResponse> completeTurn(CompleteTurnRequest request) async {
    final outcome = request.outcome;
    final state = _findRevision(outcome.turnId, request.expectedRevision);
    if (state == null ||
        !_isHead(outcome.turnId, request.expectedRevision) ||
        outcome.revision != request.expectedRevision) {
      return CompleteTurnResponse(
        status: CompleteTurnStatus.stale,
        snapshotSequence: state?.sequence ?? 0,
      );
    }
    if (state.outcome != null) {
      final same = _sameOutcome(state.outcome!, outcome);
      return CompleteTurnResponse(
        status: same
            ? CompleteTurnStatus.completed
            : CompleteTurnStatus.rejected,
        snapshotSequence: state.sequence,
        reason: same ? null : 'A different turn outcome was already committed.',
      );
    }
    if (request.expectedSnapshotSequence != state.sequence) {
      return CompleteTurnResponse(
        status: CompleteTurnStatus.stale,
        snapshotSequence: state.sequence,
      );
    }
    if (state.records.values.any((record) => !_isSettled(record, state))) {
      return CompleteTurnResponse(
        status: CompleteTurnStatus.rejected,
        snapshotSequence: state.sequence,
        reason: 'Workflow still has unsettled tasks.',
      );
    }
    state
      ..outcome = outcome
      ..sequence = state.sequence + 1;
    return CompleteTurnResponse(
      status: CompleteTurnStatus.completed,
      snapshotSequence: state.sequence,
    );
  }

  @override
  Future<WorkflowSnapshot> cancelTurn(CancelTurnRequest request) async {
    var state = _findRevision(request.turnId, request.revision);
    if (state == null) return _throwUnknown(request.turnId, request.revision);
    // A turn is one workflow across revisions, so cancelling any revision
    // cancels the head revision (e.g. a Judge REVISE re-run opened meanwhile).
    final turn = _turns[request.turnId]!;
    final headRevision = turn.headRevision;
    if (headRevision != request.revision) {
      state = turn.revisions[headRevision]!;
    }
    if (state.outcome?.status == TurnOutcomeStatus.cancelled) {
      return _snapshot(state);
    }
    if (state.outcome != null) return _snapshot(state);
    for (final record in state.records.values) {
      if (record.state == TaskState.succeeded ||
          record.state == TaskState.partial ||
          record.state == TaskState.failed ||
          record.state == TaskState.timedOut) {
        continue;
      }
      record
        ..state = TaskState.cancelled
        ..activeAttempt = null
        ..retryAt = null
        ..blockedReason = 'Turn cancelled.';
    }
    state
      ..outcome = TurnOutcome(
        turnId: request.turnId,
        revision: headRevision,
        status: TurnOutcomeStatus.cancelled,
        safeReason: 'Cancelled.',
      )
      ..sequence = state.sequence + 1;
    return _snapshot(state);
  }

  ClaimTaskAttemptResponse _claimNotReady(
    _StoredRevision state,
    String reason,
  ) => ClaimTaskAttemptResponse(
    status: ClaimTaskAttemptStatus.notReady,
    snapshotSequence: state.sequence,
    reason: reason,
  );

  WorkflowSnapshot _snapshot(_StoredRevision state) => WorkflowSnapshot(
    turnId: state.plan.turn.turnId,
    revision: state.plan.turn.revision,
    sequence: state.sequence,
    tasks: [for (final record in state.records.values) record.snapshot()],
    acceptedResults: state.results,
    currentInputVersions: state.inputVersions,
    outcome: state.outcome,
  );

  _StoredRevision _revision(String turnId, int revision) {
    final state = _findRevision(turnId, revision);
    if (state == null) throw StateError('Unknown workflow revision.');
    return state;
  }

  _StoredRevision? _findRevision(String turnId, int revision) =>
      _turns[turnId]?.revisions[revision];

  bool _isHead(String turnId, int revision) =>
      _turns[turnId]?.headRevision == revision;

  WorkflowSnapshot _throwUnknown(String turnId, int revision) =>
      throw StateError('Unknown workflow revision: $turnId/$revision.');

  bool _dependenciesAccepted(_TaskRecord record, _StoredRevision state) {
    for (final dependency in record.dependencies) {
      final result = state.results[dependency];
      final dependencyRecord = state.records[dependency];
      if (result == null ||
          dependencyRecord == null ||
          !_isAccepted(
            result,
            dependencyRecord,
            state.plan.turn.turnId,
            state.plan.turn.revision,
          )) {
        return false;
      }
    }
    return true;
  }

  bool _taskOutputInputsAvailable(ValidatedTask task, _StoredRevision state) {
    for (final binding in task.inputs.values) {
      if (binding.sourceKind != InputSourceKind.taskOutput) continue;
      final sourceId = binding.sourceId!;
      final result = state.results[sourceId];
      final record = state.records[sourceId];
      if (result == null ||
          record == null ||
          !_isAccepted(
            result,
            record,
            state.plan.turn.turnId,
            state.plan.turn.revision,
          ) ||
          !state.inputVersions.containsKey(taskOutputVersionKey(sourceId))) {
        return false;
      }
    }
    return true;
  }

  List<ConsumedInputVersion>? _requiredReads(
    ValidatedTask task,
    _StoredRevision state,
  ) {
    final required = <String, ConsumedInputVersion>{};
    for (final binding in task.inputs.values) {
      switch (binding.sourceKind) {
        case InputSourceKind.absentOptional:
          break;
        case InputSourceKind.turnInput:
          final version = state.inputVersions[binding.sourceId!];
          if (version == null) return null;
          required[version.key] = version;
          break;
        case InputSourceKind.taskOutput:
          final outputKey = taskOutputVersionKey(binding.sourceId!);
          final version = state.inputVersions[outputKey];
          if (version == null) return null;
          required[outputKey] = version;
          break;
      }
    }
    return required.values.toList();
  }

  bool _readsMatchCurrent(
    List<ConsumedInputVersion> reads,
    Map<String, ConsumedInputVersion> versions,
  ) {
    if (reads.map((read) => read.key).toSet().length != reads.length) {
      return false;
    }
    return reads.every((read) {
      final current = versions[read.key];
      return current != null && _sameVersion(read, current);
    });
  }

  bool _readsEqual(
    List<ConsumedInputVersion> left,
    List<ConsumedInputVersion> right,
  ) {
    if (left.length != right.length ||
        left.map((read) => read.key).toSet().length != left.length ||
        right.map((read) => read.key).toSet().length != right.length) {
      return false;
    }
    final byKey = {for (final read in left) read.key: read};
    return right.every((read) {
      final other = byKey[read.key];
      return other != null && _sameVersion(other, read);
    });
  }

  bool _sameVersion(ConsumedInputVersion left, ConsumedInputVersion right) =>
      left.key == right.key &&
      left.version == right.version &&
      left.digest == right.digest;

  bool _sameCorrelation(TaskCorrelation left, TaskCorrelation right) =>
      left.turnId == right.turnId &&
      left.revision == right.revision &&
      left.taskId == right.taskId &&
      left.invocationId == right.invocationId &&
      left.requestId == right.requestId &&
      left.attempt == right.attempt &&
      left.operationId == right.operationId &&
      left.implementationId == right.implementationId &&
      left.site == right.site &&
      left.inputDigest == right.inputDigest &&
      left.contractVersion == right.contractVersion &&
      left.policyVersion == right.policyVersion;

  bool _isAccepted(
    TaskOutcome result,
    _TaskRecord record,
    String turnId,
    int currentRevision,
  ) =>
      result.correlation.turnId == turnId &&
      result.correlation.revision == record.activeResultRevision &&
      result.correlation.revision <= currentRevision &&
      result.correlation.taskId == record.taskId &&
      (result.status == TaskResultStatus.succeeded ||
          result.status == TaskResultStatus.partial) &&
      ((result.status == TaskResultStatus.succeeded &&
              record.state == TaskState.succeeded) ||
          (result.status == TaskResultStatus.partial &&
              record.state == TaskState.partial));

  bool _canClaim(TaskState state) =>
      state == TaskState.pending ||
      state == TaskState.ready ||
      state == TaskState.waiting ||
      state == TaskState.blocked ||
      state == TaskState.invalidated;

  bool _isDeferrable(TaskState state) =>
      state == TaskState.waiting ||
      state == TaskState.blocked ||
      state == TaskState.failed ||
      state == TaskState.timedOut;

  bool _isTerminal(TaskState state) =>
      state == TaskState.succeeded ||
      state == TaskState.partial ||
      state == TaskState.failed ||
      state == TaskState.timedOut ||
      state == TaskState.cancelled;

  bool _isSettled(_TaskRecord record, _StoredRevision state) {
    if (_isTerminal(record.state)) return true;
    if (record.state != TaskState.blocked) return false;
    return record.dependencies.any((dependency) {
      final prerequisite = state.records[dependency];
      return prerequisite != null &&
          (prerequisite.state == TaskState.failed ||
              prerequisite.state == TaskState.timedOut ||
              prerequisite.state == TaskState.cancelled ||
              (prerequisite.state == TaskState.blocked &&
                  _isSettled(prerequisite, state)));
    });
  }

  bool _sameTurnOwnership(ResolvedTurn oldTurn, ResolvedTurn nextTurn) =>
      oldTurn.mode == nextTurn.mode &&
      oldTurn.coordinator == nextTurn.coordinator &&
      oldTurn.policyVersion == nextTurn.policyVersion &&
      oldTurn.permissions.allowCloudDelegation ==
          nextTurn.permissions.allowCloudDelegation &&
      oldTurn.permissions.shareLocation == nextTurn.permissions.shareLocation &&
      oldTurn.permissions.shareCropContext ==
          nextTurn.permissions.shareCropContext &&
      oldTurn.permissions.shareImage == nextTurn.permissions.shareImage;

  bool _sameTaskContract(ValidatedTask left, ValidatedTask right) {
    if (left.id != right.id ||
        left.operationId != right.operationId ||
        left.optional != right.optional ||
        left.dependencies
            .toSet()
            .difference(right.dependencies.toSet())
            .isNotEmpty ||
        right.dependencies
            .toSet()
            .difference(left.dependencies.toSet())
            .isNotEmpty ||
        left.inputs.length != right.inputs.length) {
      return false;
    }
    for (final entry in left.inputs.entries) {
      final other = right.inputs[entry.key];
      final binding = entry.value;
      if (other == null ||
          other.sourceKind != binding.sourceKind ||
          other.sourceId != binding.sourceId ||
          other.valueType != binding.valueType) {
        return false;
      }
    }
    return true;
  }

  bool _sameOutcome(TurnOutcome left, TurnOutcome right) =>
      left.turnId == right.turnId &&
      left.revision == right.revision &&
      left.status == right.status &&
      left.finalText == right.finalText &&
      left.safeReason == right.safeReason;

  ValidatedTask _task(ValidatedPlan plan, String taskId) =>
      plan.tasks.firstWhere((task) => task.id == taskId);
}

class _StoredTurn {
  _StoredTurn({required this.headRevision, required this.revisions});

  int headRevision;
  final Map<int, _StoredRevision> revisions;
  final Set<String> seenRequestIds = {};
  final Set<String> seenInvocationIds = {};
}

class _StoredRevision {
  _StoredRevision({
    required this.plan,
    required this.deadline,
    required this.locale,
    required this.sequence,
    required Map<String, ConsumedInputVersion> inputVersions,
    required this.records,
    Map<String, TaskOutcome> results = const {},
  }) : inputVersions = Map.of(inputVersions),
       results = Map.of(results);

  final ValidatedPlan plan;
  final DateTime deadline;
  final String locale;
  int sequence;
  final Map<String, ConsumedInputVersion> inputVersions;
  final Map<String, _TaskRecord> records;
  final Map<String, TaskOutcome> results;
  TurnOutcome? outcome;
}

class _TaskRecord {
  _TaskRecord({
    required this.taskId,
    required this.dependencies,
    this.state = TaskState.pending,
    this.consumedInputs = const [],
    this.activeResultRevision,
  });

  final String taskId;
  final List<String> dependencies;
  TaskState state;
  List<ConsumedInputVersion> consumedInputs;
  int attemptCount = 0;
  int? activeResultRevision;
  TaskCorrelation? activeAttempt;
  String? blockedReason;
  DateTime? retryAt;

  TaskRecordSnapshot snapshot() => TaskRecordSnapshot(
    taskId: taskId,
    state: state,
    dependencies: dependencies,
    consumedInputs: consumedInputs,
    attemptCount: attemptCount,
    activeResultRevision: activeResultRevision,
    activeAttempt: activeAttempt,
    blockedReason: blockedReason,
    retryAt: retryAt,
  );
}
