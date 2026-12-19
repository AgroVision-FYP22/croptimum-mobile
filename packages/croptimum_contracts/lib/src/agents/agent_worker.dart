import '../tasks/task_request.dart';
import '../tasks/task_result.dart';
import 'agent_capabilities.dart';
import 'execution_context.dart';
import 'validation_result.dart';

/// One implementation of one operation.
abstract interface class AgentWorker {
  /// What this worker can do.
  AgentCapabilities get capabilities;

  /// Checks preconditions without side effects.
  Future<ValidationResult> validateRequest(TaskRequest request);

  /// Runs the task. Every failure is a failed result, never a thrown error.
  Future<TaskResult> executeTask(TaskRequest request, ExecutionContext context);
}
