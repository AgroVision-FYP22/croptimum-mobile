import '../tasks/task_messages.dart';

enum WorkflowEventType {
  turnStarted,
  planning,
  validating,
  clarificationNeeded,
  taskStateChanged,
  waitingForResources,
  synthesizing,
  judging,
  completed,
  abstained,
  failed,
  cancelled,
}

/// Safe progress message for the Chat Repository and UI.
class WorkflowEvent {
  const WorkflowEvent({
    required this.turnId,
    required this.revision,
    required this.sequence,
    required this.type,
    this.taskId,
    this.taskState,
    this.safeSummary,
    this.outcome,
  });

  final String turnId;
  final int revision;
  final int sequence;
  final WorkflowEventType type;
  final String? taskId;
  final TaskState? taskState;
  final String? safeSummary;
  final TurnOutcome? outcome;
}

enum TurnOutcomeStatus {
  completed,
  needsInput,
  partial,
  abstained,
  failed,
  timedOut,
  cancelled,
}

class TurnOutcome {
  const TurnOutcome({
    required this.turnId,
    required this.revision,
    required this.status,
    this.finalText,
    this.safeReason,
  });

  final String turnId;
  final int revision;
  final TurnOutcomeStatus status;
  final String? finalText;
  final String? safeReason;
}
