import 'dart:async';
import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../in_memory_workflow_state_store.dart';
import 'errors.dart';
import 'value_codecs.dart';
import 'workflow_codec.dart';
import 'workflow_journal.dart';

/// A turn that was running when the app last stopped.
class RecoveredTurn {
  RecoveredTurn({required this.start, required this.snapshot});

  /// The request that started the latest revision, including its plan. Give
  /// `start.plan` to the executor's `advance` to continue the turn.
  final StartTurnRequest start;

  /// The turn as rebuilt from the journal. Tasks that were mid-run at the
  /// crash are marked failed as `interrupted`, so they can be retried.
  final WorkflowSnapshot snapshot;
}

/// A workflow store that survives a restart.
///
/// It wraps [InMemoryWorkflowStateStore], which does all the work and stays the
/// fast runtime state. Every command the inner store accepts is first applied,
/// then written to a [WorkflowJournal]. On start, the journal is replayed into
/// a fresh inner store, and every replayed response is checked against the
/// digest recorded the first time, so a damaged journal fails loudly instead of
/// producing a different history.
///
/// Calls run one at a time, in the order they arrive, so the journal order is
/// the order the changes were made. Events are published only after the journal
/// write succeeded.
///
/// If a journal write fails after a change was applied, the in-memory state is
/// ahead of the stored one. The store then refuses every call until [recover]
/// rebuilds it from the journal, so the stored history stays authoritative.
class DurableWorkflowStateStore
    implements WorkflowStateStore, WorkflowEventSource {
  DurableWorkflowStateStore._(
    this._journal,
    this._codec,
    this._clock,
    this._interruptRunningTasks,
  );

  /// Opens the store and rebuilds it from [journal].
  ///
  /// Throws [WorkflowRecoveryException] if the journal does not replay to what
  /// was recorded.
  static Future<DurableWorkflowStateStore> open({
    required WorkflowJournal journal,
    ValueCodecs? values,
    DateTime Function()? clock,
    bool interruptRunningTasks = true,
  }) async {
    final store = DurableWorkflowStateStore._(
      journal,
      WorkflowCodec(values ?? ValueCodecs.standard()),
      clock ?? DateTime.now,
      interruptRunningTasks,
    );
    await store.recover();
    return store;
  }

  final WorkflowJournal _journal;
  final WorkflowCodec _codec;
  final DateTime Function() _clock;
  final bool _interruptRunningTasks;

  InMemoryWorkflowStateStore _inner = InMemoryWorkflowStateStore();
  final Map<String, _TurnRecord> _turns = {};
  final Map<String, List<WorkflowEvent>> _events = {};
  final StreamController<WorkflowEvent> _live =
      StreamController<WorkflowEvent>.broadcast(sync: true);

  Future<void> _tail = Future.value();
  bool _needsRecovery = false;

  // ---- WorkflowStateStore ------------------------------------------------

  @override
  Future<WorkflowSnapshot> start(StartTurnRequest request) => _command(
    kind: 'start',
    turnId: request.plan.turn.turnId,
    revision: request.plan.turn.revision,
    request: () => _codec.startTurn(request),
    apply: () => _inner.start(request),
    respond: _codec.snapshot,
  );

  @override
  Future<WorkflowSnapshot> startRevision(StartRevisionRequest request) =>
      _command(
        kind: 'revision',
        turnId: request.expectedTurnId,
        revision: request.nextTurn.plan.turn.revision,
        request: () => _codec.startRevision(request),
        apply: () => _inner.startRevision(request),
        respond: _codec.snapshot,
      );

  @override
  Future<WorkflowSnapshot> readSnapshot(String turnId, int revision) =>
      _inner.readSnapshot(turnId, revision);

  @override
  Future<ClaimTaskAttemptResponse> claimTaskAttempt(
    ClaimTaskAttemptRequest request,
  ) => _command(
    kind: 'claim',
    turnId: request.correlation.turnId,
    revision: request.expectedRevision,
    request: () => _codec.claim(request),
    apply: () => _inner.claimTaskAttempt(request),
    respond: _codec.claimResponse,
  );

  @override
  Future<WorkflowSnapshot> deferTask(DeferTaskRequest request) => _command(
    kind: 'defer',
    turnId: request.turnId,
    revision: request.expectedRevision,
    request: () => _codec.defer(request),
    apply: () => _inner.deferTask(request),
    respond: _codec.snapshot,
  );

  @override
  Future<WorkflowSnapshot> recordTaskFailure(
    RecordTaskFailureRequest request,
  ) => _command(
    kind: 'failure',
    turnId: request.correlation.turnId,
    revision: request.expectedRevision,
    request: () => _codec.recordFailure(request),
    apply: () => _inner.recordTaskFailure(request),
    respond: _codec.snapshot,
  );

  @override
  Future<CommitTaskResultResponse> commitTaskResult(
    CommitTaskResultRequest request,
  ) => _command(
    kind: 'commit',
    turnId: request.result.correlation.turnId,
    revision: request.expectedRevision,
    request: () => _codec.commit(request),
    apply: () => _inner.commitTaskResult(request),
    respond: _codec.commitResponse,
  );

  @override
  Future<CompleteTurnResponse> completeTurn(CompleteTurnRequest request) =>
      _command(
        kind: 'complete',
        turnId: request.outcome.turnId,
        revision: request.expectedRevision,
        request: () => _codec.complete(request),
        apply: () => _inner.completeTurn(request),
        respond: _codec.completeResponse,
      );

  @override
  Future<WorkflowSnapshot> cancelTurn(CancelTurnRequest request) => _command(
    kind: 'cancel',
    turnId: request.turnId,
    revision: request.revision,
    request: () => _codec.cancel(request),
    apply: () => _inner.cancelTurn(request),
    respond: _codec.snapshot,
  );

  // ---- recovery, events, retention ---------------------------------------

  /// Turns that had not ended when the app last stopped.
  Future<List<RecoveredTurn>> unfinishedTurns() async {
    final turns = <RecoveredTurn>[];
    for (final MapEntry(:key, :value) in _turns.entries) {
      final snapshot = await _inner.readSnapshot(key, value.head);
      if (snapshot.outcome == null) {
        turns.add(
          RecoveredTurn(start: value.starts[value.head]!, snapshot: snapshot),
        );
      }
    }
    return turns;
  }

  /// Rebuilds the in-memory state from the journal. Call it after a
  /// [WorkflowJournalException] left the store refusing calls.
  Future<void> recover() => _serial(_recoverLocked);

  @override
  Stream<WorkflowEvent> watch(
    String turnId, {
    int afterRevision = 0,
    int afterSequence = 0,
  }) {
    late StreamController<WorkflowEvent> out;
    StreamSubscription<WorkflowEvent>? subscription;
    out = StreamController<WorkflowEvent>(
      onListen: () {
        var lastRevision = afterRevision;
        var lastSequence = afterSequence;
        bool isNew(WorkflowEvent e) =>
            e.revision > lastRevision ||
            (e.revision == lastRevision && e.sequence > lastSequence);
        void deliver(WorkflowEvent event) {
          lastRevision = event.revision;
          lastSequence = event.sequence;
          out.add(event);
        }

        for (final event in List.of(
          _events[turnId] ?? const <WorkflowEvent>[],
        )) {
          if (isNew(event)) deliver(event);
        }
        subscription = _live.stream
            .where((e) => e.turnId == turnId && isNew(e))
            .listen(deliver);
      },
      onCancel: () => subscription?.cancel(),
    );
    return out.stream;
  }

  /// Deletes the journal entries of turns that ended before [endedBefore].
  /// Returns how many entries were removed.
  Future<int> purgeEndedBefore(DateTime endedBefore) => _serial(() async {
    _checkUsable();
    final removed = await _journal.purgeEndedBefore(endedBefore);
    await _recoverLocked();
    return removed;
  });

  Future<void> close() async {
    await _serial(() async {});
    await _journal.close();
    await _live.close();
  }

  // ---- internals ---------------------------------------------------------

  Future<T> _serial<T>(Future<T> Function() action) {
    final run = _tail.then((_) => action());
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  void _checkUsable() {
    if (_needsRecovery) {
      throw WorkflowJournalException(
        'The store is refusing changes after a journal failure. '
        'Call recover() to rebuild it from the stored history.',
      );
    }
  }

  Future<T> _command<T extends Object>({
    required String kind,
    required String turnId,
    required int revision,
    required Json Function() request,
    required Future<T> Function() apply,
    required Json Function(T) respond,
  }) => _serial(
    () => _commandLocked(
      kind: kind,
      turnId: turnId,
      revision: revision,
      request: request,
      apply: apply,
      respond: respond,
    ),
  );

  Future<T> _commandLocked<T extends Object>({
    required String kind,
    required String turnId,
    required int revision,
    required Json Function() request,
    required Future<T> Function() apply,
    required Json Function(T) respond,
  }) async {
    _checkUsable();
    // Encoding first: a value that cannot be stored must fail before anything
    // changes, never after.
    final requestText = jsonEncode(request());
    final response = await apply();
    final digest = _digest(respond(response));
    try {
      await _journal.append(
        kind: kind,
        turnId: turnId,
        revision: revision,
        request: requestText,
        responseDigest: digest,
        at: _clock().toUtc(),
      );
    } on Object catch (error) {
      _needsRecovery = true;
      throw error is WorkflowJournalException
          ? error
          : WorkflowJournalException(
              'The journal could not be written.',
              cause: error,
            );
    }
    final events = await _track(kind, requestText, response);
    for (final event in events) {
      _live.add(event);
    }
    return response;
  }

  Future<void> _recoverLocked() async {
    _inner = InMemoryWorkflowStateStore();
    _turns.clear();
    _events.clear();
    for (final entry in await _journal.readAll()) {
      await _replay(entry);
    }
    _needsRecovery = false;
    if (_interruptRunningTasks) await _interruptRunning();
  }

  Future<void> _replay(JournalEntry entry) async {
    try {
      final json = (jsonDecode(entry.request) as Map).cast<String, Object?>();
      final Object response;
      final Json described;
      switch (entry.kind) {
        case 'start':
          final r = _codec.readStartTurn(json);
          final s = await _inner.start(r);
          response = s;
          described = _codec.snapshot(s);
        case 'revision':
          final r = _codec.readStartRevision(json);
          final s = await _inner.startRevision(r);
          response = s;
          described = _codec.snapshot(s);
        case 'claim':
          final r = await _inner.claimTaskAttempt(_codec.readClaim(json));
          response = r;
          described = _codec.claimResponse(r);
        case 'defer':
          final s = await _inner.deferTask(_codec.readDefer(json));
          response = s;
          described = _codec.snapshot(s);
        case 'failure':
          final s = await _inner.recordTaskFailure(
            _codec.readRecordFailure(json),
          );
          response = s;
          described = _codec.snapshot(s);
        case 'commit':
          final r = await _inner.commitTaskResult(_codec.readCommit(json));
          response = r;
          described = _codec.commitResponse(r);
        case 'complete':
          final r = await _inner.completeTurn(_codec.readComplete(json));
          response = r;
          described = _codec.completeResponse(r);
        case 'cancel':
          final s = await _inner.cancelTurn(_codec.readCancel(json));
          response = s;
          described = _codec.snapshot(s);
        default:
          throw WorkflowRecoveryException(
            entry.seq,
            'Unknown command "${entry.kind}".',
          );
      }
      if (_digest(described) != entry.responseDigest) {
        throw WorkflowRecoveryException(
          entry.seq,
          'Replaying "${entry.kind}" gave a different result than when it '
          'was recorded.',
        );
      }
      await _track(entry.kind, entry.request, response);
    } on WorkflowRecoveryException {
      rethrow;
    } on Object catch (error) {
      throw WorkflowRecoveryException(
        entry.seq,
        'Entry "${entry.kind}" could not be replayed: $error',
      );
    }
  }

  /// Marks tasks that were mid-run at a crash as failed with `interrupted`, so
  /// the executor can retry them as new attempts.
  Future<void> _interruptRunning() async {
    for (final MapEntry(:key, :value) in _turns.entries.toList()) {
      final snapshot = await _inner.readSnapshot(key, value.head);
      if (snapshot.outcome != null) continue;
      for (final task in snapshot.tasks) {
        final attempt = task.activeAttempt;
        if (attempt == null ||
            (task.state != TaskState.dispatching &&
                task.state != TaskState.running)) {
          continue;
        }
        final fresh = await _inner.readSnapshot(key, value.head);
        final request = RecordTaskFailureRequest(
          expectedRevision: value.head,
          expectedSnapshotSequence: fresh.sequence,
          correlation: attempt,
          failure: const TaskFailure(
            code: TaskFailureCode.interrupted,
            retryable: true,
            safeDetail: 'The app stopped while this task was running.',
          ),
          retryAt: _clock().toUtc(),
        );
        await _commandLocked(
          kind: 'failure',
          turnId: key,
          revision: value.head,
          request: () => _codec.recordFailure(request),
          apply: () => _inner.recordTaskFailure(request),
          respond: _codec.snapshot,
        );
      }
    }
  }

  /// Updates what the store knows about turns and returns the events a command
  /// caused.
  Future<List<WorkflowEvent>> _track(
    String kind,
    String requestText,
    Object response,
  ) async {
    final json = (jsonDecode(requestText) as Map).cast<String, Object?>();
    final events = <WorkflowEvent>[];

    Future<void> taskEvent(String turnId, int revision, String taskId) async {
      final snapshot = await _inner.readSnapshot(turnId, revision);
      final record = snapshot.tasks.firstWhere((t) => t.taskId == taskId);
      events.add(
        WorkflowEvent(
          turnId: turnId,
          revision: revision,
          sequence: snapshot.sequence,
          type: WorkflowEventType.taskStateChanged,
          taskId: taskId,
          taskState: record.state,
        ),
      );
    }

    switch (kind) {
      case 'start':
        final request = _codec.readStartTurn(json);
        final turn = request.plan.turn;
        _turns[turn.turnId] = _TurnRecord()
          ..starts[turn.revision] = request
          ..head = turn.revision;
        events.add(_started(response as WorkflowSnapshot));
      case 'revision':
        final request = _codec.readStartRevision(json);
        final turn = request.nextTurn.plan.turn;
        final record = _turns.putIfAbsent(turn.turnId, _TurnRecord.new);
        record.starts[turn.revision] = request.nextTurn;
        record.head = turn.revision;
        events.add(_started(response as WorkflowSnapshot));
      case 'claim':
        final request = _codec.readClaim(json);
        if ((response as ClaimTaskAttemptResponse).status ==
            ClaimTaskAttemptStatus.claimed) {
          await taskEvent(
            request.correlation.turnId,
            request.expectedRevision,
            request.correlation.taskId,
          );
        }
      case 'defer':
        final request = _codec.readDefer(json);
        await taskEvent(
          request.turnId,
          request.expectedRevision,
          request.taskId,
        );
      case 'failure':
        final request = _codec.readRecordFailure(json);
        await taskEvent(
          request.correlation.turnId,
          request.expectedRevision,
          request.correlation.taskId,
        );
      case 'commit':
        final request = _codec.readCommit(json);
        if ((response as CommitTaskResultResponse).status ==
            CommitTaskResultStatus.accepted) {
          await taskEvent(
            request.result.correlation.turnId,
            request.expectedRevision,
            request.result.correlation.taskId,
          );
        }
      case 'complete':
        final request = _codec.readComplete(json);
        if ((response as CompleteTurnResponse).status ==
            CompleteTurnStatus.completed) {
          events.add(
            _ended(
              request.outcome.turnId,
              request.expectedRevision,
              response.snapshotSequence,
              request.outcome,
            ),
          );
        }
      case 'cancel':
        final request = _codec.readCancel(json);
        final snapshot = response as WorkflowSnapshot;
        final outcome = snapshot.outcome;
        if (outcome != null) {
          events.add(
            _ended(
              request.turnId,
              request.revision,
              snapshot.sequence,
              outcome,
            ),
          );
        }
    }

    for (final event in events) {
      _events.putIfAbsent(event.turnId, () => []).add(event);
    }
    return events;
  }

  WorkflowEvent _started(WorkflowSnapshot snapshot) => WorkflowEvent(
    turnId: snapshot.turnId,
    revision: snapshot.revision,
    sequence: snapshot.sequence,
    type: WorkflowEventType.turnStarted,
  );

  WorkflowEvent _ended(
    String turnId,
    int revision,
    int sequence,
    TurnOutcome outcome,
  ) => WorkflowEvent(
    turnId: turnId,
    revision: revision,
    sequence: sequence,
    type: switch (outcome.status) {
      TurnOutcomeStatus.completed ||
      TurnOutcomeStatus.partial => WorkflowEventType.completed,
      TurnOutcomeStatus.needsInput => WorkflowEventType.clarificationNeeded,
      TurnOutcomeStatus.abstained => WorkflowEventType.abstained,
      TurnOutcomeStatus.failed ||
      TurnOutcomeStatus.timedOut => WorkflowEventType.failed,
      TurnOutcomeStatus.cancelled => WorkflowEventType.cancelled,
    },
    outcome: outcome,
  );

  String _digest(Json described) =>
      bytesDigest(utf8.encode(jsonEncode(described)));
}

class _TurnRecord {
  final Map<int, StartTurnRequest> starts = {};
  int head = 0;
}
