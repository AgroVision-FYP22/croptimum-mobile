import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'turn_inputs/turn_inputs.dart';

/// A plan proposed without the language model, for when the Planner cannot be
/// used or its answer was rejected.
///
/// Agents are picked by the keywords they register, and by a photo for any
/// agent that needs one. Each port is bound to the turn input of its type, or
/// to the output of an earlier task of its type. A required input that is
/// empty is still bound: the plan validator then reports it as missing, so the
/// farmer is asked for it instead of the agent being left out.
///
/// Returns null when no agent matches. Operations whose required input has no
/// source of its type at all are left out.
PlannerProposal? fallbackProposal({
  required List<AgentRegistration> registrations,
  required OperationCatalog catalog,
  required String question,
  required String locale,
  required TurnInputs inputs,
}) {
  final language = languageOf(locale).language;
  final wanted = {...keywordFallback(registrations, question, language)};
  if (inputs.has(turnSlotPhoto)) {
    for (final spec in catalog.operations) {
      if (spec.inputs.any((p) => p.required && p.type == photoValueType)) {
        wanted.add(spec.id);
      }
    }
  }

  final tasks = <ProposedTask>[];
  final outputs = <String, ValueType>{};
  for (final spec in catalog.operations) {
    if (!wanted.contains(spec.id)) continue;
    final bindings = <String, InputBinding>{};
    var satisfiable = true;
    for (final port in spec.inputs) {
      final slot = _slotOfType(port.type);
      if (slot != null && (port.required || inputs.has(slot))) {
        bindings[port.name] = InputBinding(
          sourceKind: InputSourceKind.turnInput,
          sourceId: slot,
          valueType: port.type,
        );
        continue;
      }
      final producer = outputs.entries
          .where((entry) => entry.value == port.type)
          .map((entry) => entry.key)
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
        satisfiable = false;
        break;
      }
    }
    if (!satisfiable) continue;
    final id = 't${tasks.length + 1}';
    tasks.add(
      ProposedTask(
        id: id,
        operationId: spec.id,
        inputs: bindings,
        optional: false,
      ),
    );
    outputs[id] = spec.outputType;
  }
  if (tasks.isEmpty) return null;
  return PlannerProposal(
    schemaVersion: 1,
    action: PlannerAction.dispatch,
    tasks: tasks,
  );
}

String? _slotOfType(ValueType type) {
  for (final slot in TurnInputs.slotTypes.entries) {
    if (slot.value == type) return slot.key;
  }
  return null;
}
