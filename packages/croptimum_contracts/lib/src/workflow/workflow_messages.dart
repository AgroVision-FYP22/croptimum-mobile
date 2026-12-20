import '../planning/planning_messages.dart';
import '../tasks/task_messages.dart';
import 'workflow_events.dart';

/// Starts execution only after planning and validation have completed.
class StartTurnRequest {
  StartTurnRequest({
    required this.plan,
    required this.deadline,
    required this.locale,
    required this.initialSnapshotSequence,
    Map<String, ConsumedInputVersion> initialInputVersions = const {},
  }) : initialInputVersions = Map.unmodifiable(initialInputVersions) {
    if (initialSnapshotSequence < 0) {
      throw ArgumentError.value(
        initialSnapshotSequence,
        'initialSnapshotSequence',
      );
    }
    if (initialInputVersions.entries.any(
          (entry) => entry.key != entry.value.key,
        ) ||
        initialInputVersions.keys.any(isTaskOutputVersionKey)) {
      throw ArgumentError(
        'Initial versions must be keyed turn inputs, not task outputs.',
      );
    }
  }

  final ValidatedPlan plan;
  final DateTime deadline;
  final String locale;
  final int initialSnapshotSequence;
  final Map<String, ConsumedInputVersion> initialInputVersions;
}

/// Atomically opens a same-workflow revision and installs only results that
/// passed Dependency Engine reuse checks.
class StartRevisionRequest {
  StartRevisionRequest({
    required this.nextTurn,
    required this.expectedTurnId,
    required this.expectedPreviousRevision,
    required Map<String, ConsumedInputVersion> currentInputVersions,
    required Set<String> affectedTaskIds,
    required Map<String, TaskOutcome> reusableResults,
    required Map<String, String> invalidatedResultReasons,
  }) : affectedTaskIds = Set.unmodifiable(affectedTaskIds),
       reusableResults = Map.unmodifiable(reusableResults),
       invalidatedResultReasons = Map.unmodifiable(invalidatedResultReasons),
       currentInputVersions = Map.unmodifiable(currentInputVersions) {
    if (nextTurn.plan.turn.revision != expectedPreviousRevision + 1 ||
        nextTurn.plan.turn.turnId != expectedTurnId) {
      throw ArgumentError('A revision must advance the same workflow by one.');
    }
    final taskIds = nextTurn.plan.tasks.map((task) => task.id).toSet();
    if (reusableResults.keys.any(affectedTaskIds.contains)) {
      throw ArgumentError('An affected task result cannot be reused.');
    }
    if (!taskIds.containsAll(affectedTaskIds) ||
        !taskIds.containsAll(reusableResults.keys) ||
        currentInputVersions.entries.any(
          (entry) => entry.key != entry.value.key,
        )) {
      throw ArgumentError(
        'Revision impact references a task outside the plan.',
      );
    }
  }

  final StartTurnRequest nextTurn;
  final String expectedTurnId;
  final int expectedPreviousRevision;

  /// Current versions read during correction analysis. Blackboard carries
  /// output versions only for results accepted for reuse.
  final Map<String, ConsumedInputVersion> currentInputVersions;
  final Set<String> affectedTaskIds;
  final Map<String, TaskOutcome> reusableResults;
  final Map<String, String> invalidatedResultReasons;
}

class CancelTurnRequest {
  const CancelTurnRequest({required this.turnId, required this.revision});

  final String turnId;
  final int revision;
}

class TaskRecordSnapshot {
  TaskRecordSnapshot({
    required this.taskId,
    required this.state,
    required List<String> dependencies,
    required List<ConsumedInputVersion> consumedInputs,
    this.attemptCount = 0,
    this.activeResultRevision,
    this.activeAttempt,
    this.blockedReason,
    this.retryAt,
  }) : dependencies = List.unmodifiable(dependencies),
       consumedInputs = List.unmodifiable(consumedInputs) {
    if (attemptCount < 0) {
      throw ArgumentError.value(attemptCount, 'attemptCount');
    }
    if (activeResultRevision != null && activeResultRevision! < 1) {
      throw ArgumentError.value(activeResultRevision, 'activeResultRevision');
    }
  }

  final String taskId;
  final TaskState state;
  final List<String> dependencies;
  final List<ConsumedInputVersion> consumedInputs;
  final int attemptCount;

  /// Revision of the result currently exposed for this task. It can refer to
  /// an earlier revision when the result was safely carried forward.
  final int? activeResultRevision;
  final TaskCorrelation? activeAttempt;
  final String? blockedReason;

  /// Earliest time a retryable failure may be re-claimed. Set by
  /// `recordTaskFailure` when the Executor supplies a retry time; cleared when
  /// the task is next claimed. The Executor owns this timing decision.
  final DateTime? retryAt;
}

/// Immutable dependency/execution view; workers receive only their task inputs.
class WorkflowSnapshot {
  WorkflowSnapshot({
    required this.turnId,
    required this.revision,
    required this.sequence,
    required List<TaskRecordSnapshot> tasks,
    required Map<String, TaskOutcome> acceptedResults,
    Map<String, ConsumedInputVersion> currentInputVersions = const {},
    this.outcome,
  }) : tasks = List.unmodifiable(tasks),
       acceptedResults = Map.unmodifiable(acceptedResults),
       currentInputVersions = Map.unmodifiable(currentInputVersions) {
    if (currentInputVersions.entries.any(
      (entry) => entry.key != entry.value.key,
    )) {
      throw ArgumentError('Input version map keys must match their records.');
    }
    if (outcome != null &&
        (outcome!.turnId != turnId || outcome!.revision != revision)) {
      throw ArgumentError('Workflow outcome belongs to a different revision.');
    }
  }

  final String turnId;
  final int revision;
  final int sequence;
  final List<TaskRecordSnapshot> tasks;
  final Map<String, TaskOutcome> acceptedResults;

  /// Current Blackboard versions of the turn inputs and task outputs.
  final Map<String, ConsumedInputVersion> currentInputVersions;
  final TurnOutcome? outcome;
}

class CommitTaskResultRequest {
  const CommitTaskResultRequest({
    required this.expectedRevision,
    required this.expectedSnapshotSequence,
    required this.result,
  });

  final int expectedRevision;
  final int expectedSnapshotSequence;
  final TaskOutcome result;
}

enum CommitTaskResultStatus { accepted, duplicate, stale, rejected }

class CommitTaskResultResponse {
  const CommitTaskResultResponse({
    required this.status,
    required this.snapshotSequence,
    this.reason,
  });

  final CommitTaskResultStatus status;
  final int snapshotSequence;
  final String? reason;
}

class CompleteTurnRequest {
  const CompleteTurnRequest({
    required this.expectedRevision,
    required this.expectedSnapshotSequence,
    required this.outcome,
  });

  final int expectedRevision;
  final int expectedSnapshotSequence;
  final TurnOutcome outcome;
}

enum CompleteTurnStatus { completed, stale, rejected }

class CompleteTurnResponse {
  const CompleteTurnResponse({
    required this.status,
    required this.snapshotSequence,
    this.reason,
  });

  final CompleteTurnStatus status;
  final int snapshotSequence;
  final String? reason;
}

class ClaimTaskAttemptRequest {
  ClaimTaskAttemptRequest({
    required this.expectedRevision,
    required this.expectedSnapshotSequence,
    required this.correlation,
    required List<ConsumedInputVersion> inputs,
  }) : inputs = List.unmodifiable(inputs) {
    if (expectedRevision < 1 || expectedSnapshotSequence < 0) {
      throw ArgumentError('Task claim revision or sequence is invalid.');
    }
  }

  final int expectedRevision;
  final int expectedSnapshotSequence;
  final TaskCorrelation correlation;
  final List<ConsumedInputVersion> inputs;
}

enum ClaimTaskAttemptStatus { claimed, stale, notReady, alreadyClaimed }

class ClaimTaskAttemptResponse {
  const ClaimTaskAttemptResponse({
    required this.status,
    required this.snapshotSequence,
    this.reason,
  });

  final ClaimTaskAttemptStatus status;
  final int snapshotSequence;
  final String? reason;
}

class DeferTaskRequest {
  const DeferTaskRequest({
    required this.turnId,
    required this.expectedRevision,
    required this.expectedSnapshotSequence,
    required this.taskId,
    required this.state,
    required this.reason,
  });

  final String turnId;
  final int expectedRevision;
  final int expectedSnapshotSequence;
  final String taskId;
  final TaskState state;
  final String reason;
}

class RecordTaskFailureRequest {
  const RecordTaskFailureRequest({
    required this.expectedRevision,
    required this.expectedSnapshotSequence,
    required this.correlation,
    required this.failure,
    required this.retryAt,
  });

  final int expectedRevision;
  final int expectedSnapshotSequence;
  final TaskCorrelation correlation;
  final TaskFailure failure;
  final DateTime? retryAt;
}

/// Blackboard-facing state API. Implementations own transactions and
/// persistence; orchestration owns policy and scheduling decisions.
abstract interface class WorkflowStateStore {
  Future<WorkflowSnapshot> start(StartTurnRequest request);

  Future<WorkflowSnapshot> startRevision(StartRevisionRequest request);

  Future<WorkflowSnapshot> readSnapshot(String turnId, int revision);

  Future<ClaimTaskAttemptResponse> claimTaskAttempt(
    ClaimTaskAttemptRequest request,
  );

  Future<WorkflowSnapshot> deferTask(DeferTaskRequest request);

  Future<WorkflowSnapshot> recordTaskFailure(RecordTaskFailureRequest request);

  Future<CommitTaskResultResponse> commitTaskResult(
    CommitTaskResultRequest request,
  );

  Future<CompleteTurnResponse> completeTurn(CompleteTurnRequest request);

  Future<WorkflowSnapshot> cancelTurn(CancelTurnRequest request);
}
