import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'task_placement_coordinator.dart';

/// Live, read-only context gathered by app/runtime adapters at placement time.
/// Registry, device, network, and budget implementations remain outside this
/// deterministic request builder.
class PlacementRuntimeContext {
  PlacementRuntimeContext({
    required this.turn,
    required this.catalog,
    required List<ImplementationDescriptor> candidates,
    required Map<String, ImplementationAvailability> availability,
    required this.inputDigest,
    required this.resources,
    required this.network,
    required this.budget,
    required this.now,
    required this.locale,
    required Map<String, ImplementationCostEstimate> estimates,
    this.maximumQualityLoss = 1,
    this.previousImplementationId,
    this.previousImplementationSelectedAt,
  }) : candidates = List.unmodifiable(candidates),
       availability = Map.unmodifiable(availability),
       estimates = Map.unmodifiable(estimates);

  final ResolvedTurn turn;
  final OperationCatalog catalog;
  final List<ImplementationDescriptor> candidates;
  final Map<String, ImplementationAvailability> availability;
  final String inputDigest;
  final PlacementResourceSnapshot resources;
  final NetworkSnapshot network;
  final ExecutionBudget budget;
  final DateTime now;
  final String locale;
  final Map<String, ImplementationCostEstimate> estimates;
  final double maximumQualityLoss;
  final String? previousImplementationId;
  final DateTime? previousImplementationSelectedAt;
}

/// Supplies volatile observations and registry options for one task decision.
abstract interface class PlacementRuntimeContextSource {
  Future<PlacementRuntimeContext> read(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  );
}

/// Builds a policy request from validated task bindings and the matching
/// operation catalog, deriving contract version and input privacy classes.
class CatalogPlacementRequestProvider implements PlacementRequestProvider {
  const CatalogPlacementRequestProvider(this.contextSource);

  final PlacementRuntimeContextSource contextSource;

  @override
  Future<PlacementRequest> create(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final context = await contextSource.read(task, snapshot);
    final turn = context.turn;
    final catalog = context.catalog;
    if (turn.coordinator != TurnCoordinator.mobile ||
        turn.turnId != snapshot.turnId ||
        turn.revision != snapshot.revision ||
        catalog.turnId != turn.turnId ||
        catalog.revision != turn.revision ||
        catalog.mode != turn.mode ||
        catalog.policyVersion != turn.policyVersion) {
      throw StateError(
        'Placement context does not match the active phone-owned turn.',
      );
    }

    final operation = catalog.operation(task.operationId);
    if (operation == null) {
      throw StateError(
        'The task operation is absent from the turn-scoped catalog.',
      );
    }
    final portsByName = {for (final port in operation.inputs) port.name: port};
    if (task.inputs.length != portsByName.length ||
        task.inputs.keys.any((name) => !portsByName.containsKey(name))) {
      throw StateError(
        'Validated task bindings no longer match the operation signature.',
      );
    }

    final privacyClasses = <String>{};
    for (final entry in task.inputs.entries) {
      if (entry.value.sourceKind == InputSourceKind.absentOptional) continue;
      privacyClasses.add(portsByName[entry.key]!.privacyClass);
    }

    return PlacementRequest(
      turn: turn,
      task: task,
      candidates: context.candidates,
      availability: context.availability,
      inputDigest: context.inputDigest,
      contractVersion: operation.contractVersion,
      resources: context.resources,
      network: context.network,
      budget: context.budget,
      now: context.now,
      locale: context.locale,
      requiredPrivacyClasses: privacyClasses,
      estimates: context.estimates,
      maximumQualityLoss: context.maximumQualityLoss,
      previousImplementationId: context.previousImplementationId,
      previousImplementationSelectedAt:
          context.previousImplementationSelectedAt,
    );
  }
}
