import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/fake_disease_knowledge.dart';
import '../fakes/recording_diagnostic_sink.dart';

void main() {
  late AgentRegistry registry;

  setUp(() {
    registry = AgentRegistry(clock: FakeClock());
  });

  void register() => registerDiseaseWorkers(
    registry,
    knowledge: FakeDiseaseKnowledge(),
    diagnostics: RecordingDiagnosticSink(),
  );

  test('registers disease.lookup as ready on the local site', () {
    register();
    final found = registry.match(
      'disease.lookup',
      allowedSites: {ExecutionSite.local},
    );
    expect(found, hasLength(1));
    expect(found.single.capabilities.implId, 'disease.lookup.local.v1');
    expect(found.single.worker, isA<DiseaseLookupWorker>());
  });

  test('is not offered when only the cloud is allowed', () {
    register();
    expect(
      registry.match('disease.lookup', allowedSites: {ExecutionSite.cloud}),
      isEmpty,
    );
  });

  test('shows the planner the operation and its ports only', () {
    register();
    final catalog = registry.operationCatalog().single;
    expect(catalog.op, 'disease.lookup');
    expect(catalog.ports, {'aspect': 'text', 'crop': 'text', 'topic': 'text'});
    expect(catalog.requiredPorts, {'crop', 'topic'});
    expect(catalog.payloadType, 'Guidance');
  });

  test('does not register disease.identify yet', () {
    register();
    expect(registry.candidates('disease.identify'), isEmpty);
  });

  test('registering twice is refused', () {
    register();
    expect(
      register,
      throwsA(
        isA<RegistryException>().having(
          (e) => e.code,
          'code',
          RegistryErrorCode.duplicateImpl,
        ),
      ),
    );
  });

  test('refuses registration after the registry is sealed', () {
    registry.seal();
    expect(
      register,
      throwsA(
        isA<RegistryException>().having(
          (e) => e.code,
          'code',
          RegistryErrorCode.sealed,
        ),
      ),
    );
  });
}
