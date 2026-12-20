import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Sends each task to the runner that owns its operation.
///
/// The executor takes one [TaskRunner]. This is that runner, so many agents can
/// serve one turn. It uses no language model: routing is a lookup by operation
/// ID, and it never throws. A runner that throws, or an operation nobody
/// handles, becomes a failed result that the executor can record, retry or
/// report.
class OperationRouter implements TaskRunner {
  /// [runners] maps each operation to its runner. [clock] stamps results the
  /// router itself produces. [onRunnerError] is told about every error a runner
  /// threw, so it can be logged: the router does not hide it.
  OperationRouter(
    Map<OperationId, TaskRunner> runners, {
    DateTime Function()? clock,
    this.onRunnerError,
  }) : _runners = Map.unmodifiable(runners),
       _clock = clock ?? DateTime.now;

  /// Builds a router from pairs, so that two runners claiming one operation is
  /// caught instead of one silently replacing the other.
  ///
  /// Throws [ArgumentError] on a duplicate operation.
  factory OperationRouter.fromEntries(
    Iterable<MapEntry<OperationId, TaskRunner>> entries, {
    DateTime Function()? clock,
    void Function(OperationId, Object, StackTrace)? onRunnerError,
  }) {
    final runners = <OperationId, TaskRunner>{};
    for (final entry in entries) {
      if (runners.containsKey(entry.key)) {
        throw ArgumentError(
          'Two runners claim the operation ${entry.key.value}.',
        );
      }
      runners[entry.key] = entry.value;
    }
    return OperationRouter(runners, clock: clock, onRunnerError: onRunnerError);
  }

  final Map<OperationId, TaskRunner> _runners;
  final DateTime Function() _clock;
  final void Function(OperationId, Object, StackTrace)? onRunnerError;

  /// The operations this router can run.
  Iterable<OperationId> get operations => _runners.keys;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final operation = request.correlation.operationId;
    final runner = _runners[operation];
    if (runner == null) {
      return _failed(
        request,
        TaskFailureCode.unsupported,
        'No agent handles ${operation.value}.',
      );
    }
    try {
      return await runner.run(request);
    } on Object catch (error, stack) {
      onRunnerError?.call(operation, error, stack);
      return _failed(
        request,
        TaskFailureCode.badResult,
        'The ${operation.value} agent failed unexpectedly '
        '(${error.runtimeType}).',
      );
    }
  }

  TaskOutcome _failed(
    TaskInvocation request,
    TaskFailureCode code,
    String detail,
  ) => TaskOutcome(
    correlation: request.correlation,
    status: TaskResultStatus.failed,
    reads: request.reads,
    failure: TaskFailure(code: code, retryable: false, safeDetail: detail),
    producedAt: _clock().toUtc(),
    implementationVersion: 'router-1',
  );
}
