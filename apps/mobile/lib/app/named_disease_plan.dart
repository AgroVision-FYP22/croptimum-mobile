import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'turn_inputs/turn_inputs.dart';

/// Whether an English question names a disease in the guide. The crop is null
/// when it is not known.
typedef DiseaseNameCheck = Future<bool> Function(String question, String? crop);

/// Looks a disease up in the guide instead of asking for a photo.
///
/// Planner v1 never learned the disease operations and picks
/// `disease.identify` even when the farmer names the disease and sends no
/// photo. That task becomes `disease.lookup` here, so the farmer is not asked
/// for a photo the answer does not need.
///
/// [proposal] is returned as it is when there is a photo, when no disease is
/// named, or when the turn does not offer the lookup.
Future<PlannerProposal> lookUpNamedDisease(
  PlannerProposal proposal, {
  required OperationCatalog catalog,
  required TurnInputs inputs,
  required String question,
  required DiseaseNameCheck namesDisease,
}) async {
  bool identifies(ProposedTask task) =>
      task.operationId == diseaseIdentifyOperation;

  if (inputs.has(turnSlotPhoto) || !proposal.tasks.any(identifies)) {
    return proposal;
  }
  final lookup = catalog.operations
      .where((spec) => spec.id == diseaseLookupOperation)
      .firstOrNull;
  if (lookup == null) return proposal;
  final crop = inputs.values[turnSlotCrop]?.value;
  if (!await namesDisease(question, crop is String ? crop : null)) {
    return proposal;
  }

  // One lookup answers the question, so the others of either kind are dropped
  // and whatever used their result takes this one's.
  final replaced = {
    for (final task in proposal.tasks)
      if (identifies(task) || task.operationId == diseaseLookupOperation)
        task.id,
  };
  final kept = replaced.first;
  final slots = inputs.planningInputs;
  return PlannerProposal(
    schemaVersion: proposal.schemaVersion,
    action: proposal.action,
    clarificationSlot: proposal.clarificationSlot,
    tasks: [
      for (final task in proposal.tasks)
        if (task.id == kept)
          ProposedTask(
            id: kept,
            operationId: lookup.id,
            optional: task.optional,
            inputs: {
              for (final port in lookup.inputs)
                port.name: InputBinding(
                  sourceKind: InputSourceKind.turnInput,
                  sourceId: slots
                      .firstWhere((slot) => slot.type == port.type)
                      .name,
                  valueType: port.type,
                ),
            },
          )
        else if (!replaced.contains(task.id))
          ProposedTask(
            id: task.id,
            operationId: task.operationId,
            optional: task.optional,
            inputs: {
              for (final MapEntry(key: port, value: source)
                  in task.inputs.entries)
                port:
                    source.sourceKind == InputSourceKind.taskOutput &&
                        replaced.contains(source.sourceId)
                    ? InputBinding(
                        sourceKind: InputSourceKind.taskOutput,
                        sourceId: kept,
                        valueType: source.valueType,
                      )
                    : source,
            },
          ),
    ],
  );
}
