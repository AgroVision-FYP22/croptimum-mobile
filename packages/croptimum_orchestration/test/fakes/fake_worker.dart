import 'package:croptimum_contracts/croptimum_contracts.dart';

/// A worker that only declares capabilities; mode resolution never runs it.
final class FakeWorker implements AgentWorker {
  FakeWorker(this.capabilities);

  @override
  final AgentCapabilities capabilities;

  @override
  Future<ValidationResult> validateRequest(TaskRequest request) =>
      throw UnimplementedError('the resolver must not validate requests');

  @override
  Future<TaskResult> executeTask(
    TaskRequest request,
    ExecutionContext context,
  ) => throw UnimplementedError('the resolver must not execute tasks');
}
