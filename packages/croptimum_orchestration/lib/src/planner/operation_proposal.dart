import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

/// Builds the task graph for the [wanted] operations without a model.
///
/// Each port takes the turn input of its type, or the output of the operation
/// that produces its type; a producer that a required port needs is added. A
/// required input that is empty is still bound, so the plan validator reports
/// it as missing and the farmer is asked for it.
///
/// An operation with a required port that nothing can provide is left out.
/// Returns null when no operation is left.
PlannerProposal? proposeOperations({
  required OperationCatalog catalog,
  required List<PlanningInput> inputs,
  required Set<OperationId> wanted,
}) {
  final tasks = <ProposedTask>[];
  final taskFor = <OperationId, String?>{};

  String? add(OperationSpec spec) {
    if (taskFor.containsKey(spec.id)) return taskFor[spec.id];
    taskFor[spec.id] = null; // Also stops a cycle of producers.
    final bindings = <String, InputBinding>{};
    for (final port in spec.inputs) {
      final slot = inputs.where((i) => i.type == port.type).firstOrNull;
      if (slot != null && (port.required || slot.present)) {
        bindings[port.name] = InputBinding(
          sourceKind: InputSourceKind.turnInput,
          sourceId: slot.name,
          valueType: port.type,
        );
        continue;
      }
      final producer = catalog.operations
          .where((other) => other.outputType == port.type)
          .where((other) => port.required || wanted.contains(other.id))
          .map(add)
          .nonNulls
          .firstOrNull;
      if (producer != null) {
        bindings[port.name] = InputBinding(
          sourceKind: InputSourceKind.taskOutput,
          sourceId: producer,
          valueType: port.type,
        );
      } else if (!port.required) {
        bindings[port.name] = InputBinding(
          sourceKind: InputSourceKind.absentOptional,
          valueType: port.type,
        );
      } else {
        return null;
      }
    }
    final id = 't${tasks.length + 1}';
    tasks.add(
      ProposedTask(
        id: id,
        operationId: spec.id,
        inputs: bindings,
        optional: false,
      ),
    );
    return taskFor[spec.id] = id;
  }

  for (final spec in catalog.operations) {
    if (wanted.contains(spec.id)) add(spec);
  }
  if (tasks.isEmpty) return null;
  return PlannerProposal(
    schemaVersion: plannerSchemaVersion,
    action: PlannerAction.dispatch,
    tasks: tasks,
  );
}
