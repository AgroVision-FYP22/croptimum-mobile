import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'turn_inputs/turn_inputs.dart';

/// A plan proposed without the language model, for when the Planner cannot be
/// used or its answer was rejected.
///
/// Agents are picked by the keywords they register, and by a photo for any
/// agent that needs one. [proposeOperations] then binds their inputs.
///
/// With [useKeywords] false only the photo picks agents.
///
/// Returns null when no agent matches, or none of the matching operations can
/// be planned.
PlannerProposal? fallbackProposal({
  required List<AgentRegistration> registrations,
  required OperationCatalog catalog,
  required String question,
  required String locale,
  required TurnInputs inputs,
  bool useKeywords = true,
}) {
  final language = languageOf(locale).language;
  final wanted = {
    if (useKeywords) ...keywordFallback(registrations, question, language),
  };
  if (inputs.has(turnSlotPhoto)) {
    for (final spec in catalog.operations) {
      if (spec.inputs.any((p) => p.required && p.type == photoValueType)) {
        wanted.add(spec.id);
      }
    }
  }

  // Few messages hold a soil test, and a keyword such as "urea" does not ask
  // about one, so its operation is planned only when a test was read.
  if (!inputs.has(turnSlotSoilTest)) {
    for (final spec in catalog.operations) {
      if (spec.inputs.any((p) => p.required && p.type == soilTestValueType)) {
        wanted.remove(spec.id);
      }
    }
  }

  // A named pest is looked up. Without a photo there is nothing to identify,
  // so the farmer is not asked for one; without a name nothing is looked up.
  for (final spec in catalog.operations) {
    final needs = {
      for (final port in spec.inputs)
        if (port.required) port.type,
    };
    if (needs.contains(pestNameValueType)) {
      if (!inputs.has(turnSlotPestName)) {
        wanted.remove(spec.id);
      } else if (useKeywords) {
        wanted.add(spec.id);
      }
    } else if (needs.contains(photoValueType) &&
        spec.outputType == pestFindingValueType &&
        inputs.has(turnSlotPestName) &&
        !inputs.has(turnSlotPhoto)) {
      wanted.remove(spec.id);
    }
  }

  // The photo is checked for diseases, so the lookup, which could only say that
  // no disease was named, is left out.
  if (wanted.contains(diseaseIdentifyOperation) && inputs.has(turnSlotPhoto)) {
    wanted.remove(diseaseLookupOperation);
  }

  return proposeOperations(
    catalog: catalog,
    inputs: inputs.planningInputs,
    wanted: wanted,
  );
}
