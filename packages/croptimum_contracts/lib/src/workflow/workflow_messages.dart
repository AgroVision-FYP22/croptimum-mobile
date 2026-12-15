import '../planning/planning_messages.dart';
import '../tasks/task_messages.dart';

/// Starts execution only after planning and validation have completed.
class StartTurnRequest {
  StartTurnRequest({
    required this.plan,
    required this.deadline,
    required this.initialSnapshotSequence,
  }) {
    if (initialSnapshotSequence < 0) {
      throw ArgumentError.value(
        initialSnapshotSequence,
        'initialSnapshotSequence',
      );
    }
  }

  final ValidatedPlan plan;
  final DateTime deadline;
  final int initialSnapshotSequence;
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
    this.activeAttempt,
    this.blockedReason,
  }) : dependencies = List.unmodifiable(dependencies),
       consumedInputs = List.unmodifiable(consumedInputs);

  final String taskId;
  final TaskState state;
  final List<String> dependencies;
  final List<ConsumedInputVersion> consumedInputs;
  final TaskCorrelation? activeAttempt;
  final String? blockedReason;
}

/// Immutable dependency/execution view; workers receive only their task inputs.
class WorkflowSnapshot {
  WorkflowSnapshot({
    required this.turnId,
    required this.revision,
    required this.sequence,
    required List<TaskRecordSnapshot> tasks,
    required Map<String, TaskResult> acceptedResults,
  }) : tasks = List.unmodifiable(tasks),
       acceptedResults = Map.unmodifiable(acceptedResults);

  final String turnId;
  final int revision;
  final int sequence;
  final List<TaskRecordSnapshot> tasks;
  final Map<String, TaskResult> acceptedResults;
}

class CommitTaskResultRequest {
  const CommitTaskResultRequest({
    required this.expectedRevision,
    required this.expectedSnapshotSequence,
    required this.result,
  });

  final int expectedRevision;
  final int expectedSnapshotSequence;
  final TaskResult result;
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
