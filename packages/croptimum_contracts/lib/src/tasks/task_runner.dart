import 'task_messages.dart';

/// Runs one attempt of a task and returns its result.
///
/// Agents implement this port for the operations they own. A worker returns a
/// failed result for an expected problem instead of throwing, and never writes
/// workflow state: the executor validates and commits what it returns.
abstract interface class TaskRunner {
  Future<TaskOutcome> run(TaskInvocation request);
}
