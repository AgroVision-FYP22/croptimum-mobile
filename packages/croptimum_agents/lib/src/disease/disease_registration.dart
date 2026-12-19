import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_gate_config.dart';
import 'disease_identify_worker.dart';
import 'disease_lookup_worker.dart';

/// Registers `disease.lookup` and `disease.identify` in [registry] during app
/// bootstrap.
///
/// Asks [analyzer] which model it runs, for the identify worker's
/// `requiredModels`, so the call waits for that answer.
/// [preprocessingHash] identifies the model's preprocessing in the evidence
/// record. [gateConfig] defaults to the uncalibrated placeholder.
///
/// Throws `PortException` if the analyzer can't describe its model; nothing is
/// registered then. Throws [RegistryException] if the registry refuses a
/// worker. Lookup is registered first, so a refusal of identify leaves lookup
/// registered; the registry has no way to undo a registration.
///
/// Call it once at app startup, before the registry is sealed. A failure
/// there aborts setup, so the half-registered registry is never used.
Future<void> registerDiseaseWorkers(
  AgentRegistry registry, {
  required DiseaseKnowledge knowledge,
  required LeafImageAnalyzer analyzer,
  required String preprocessingHash,
  required DiagnosticSink diagnostics,
  DiseaseGateConfig? gateConfig,
}) async {
  final coverage = await analyzer.coverage();
  registry.register(
    DiseaseLookupWorker(knowledge: knowledge, diagnostics: diagnostics),
  );
  registry.register(
    DiseaseIdentifyWorker(
      analyzer: analyzer,
      knowledge: knowledge,
      diagnostics: diagnostics,
      modelId: coverage.modelId,
      preprocessingHash: preprocessingHash,
      gateConfig: gateConfig,
    ),
  );
}
