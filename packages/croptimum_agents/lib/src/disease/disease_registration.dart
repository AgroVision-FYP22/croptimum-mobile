import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_lookup_worker.dart';

/// Registers the disease workers in [registry] during app bootstrap.
///
/// Registers `disease.lookup` only; `disease.identify` is added with its worker.
/// Throws [RegistryException] if the registry refuses a worker.
void registerDiseaseWorkers(
  AgentRegistry registry, {
  required DiseaseKnowledge knowledge,
  required DiagnosticSink diagnostics,
}) {
  registry.register(
    DiseaseLookupWorker(knowledge: knowledge, diagnostics: diagnostics),
  );
}
