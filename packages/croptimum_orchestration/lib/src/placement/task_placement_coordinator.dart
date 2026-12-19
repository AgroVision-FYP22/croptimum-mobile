import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../workflow_executor/workflow_executor.dart';
import 'task_placement_policy.dart';

/// Assembles current registry, resource, network and estimate snapshots for a
/// validated task. Implementations belong to the app composition/runtime.
abstract interface class PlacementRequestProvider {
  Future<PlacementRequest> create(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  );
}

/// Read-only lookup used by the Executor after Placement selects an ID.
abstract interface class PlacementImplementationResolver {
  Future<ImplementationDescriptor?> resolve(String implementationId);
}

/// Adapts the pure policy to the Executor's placement port.
class PolicyTaskPlacementCoordinator implements TaskPlacementCoordinator {
  const PolicyTaskPlacementCoordinator({
    required this.policy,
    required this.requestProvider,
    required this.implementationResolver,
  });

  final TaskPlacementPolicy policy;
  final PlacementRequestProvider requestProvider;
  final PlacementImplementationResolver implementationResolver;

  @override
  Future<TaskPlacementDecision> place(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final request = await requestProvider.create(task, snapshot);
    if (request.task.id != task.id ||
        request.task.operationId != task.operationId ||
        request.turn.turnId != snapshot.turnId ||
        request.turn.revision != snapshot.revision) {
      throw StateError(
        'Placement request context does not match the active task snapshot.',
      );
    }
    return policy.select(request);
  }

  @override
  Future<ImplementationDescriptor?> implementation(String implementationId) =>
      implementationResolver.resolve(implementationId);
}
