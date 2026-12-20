import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/fake_disease_knowledge.dart';
import '../fakes/fake_leaf_image_analyzer.dart';
import '../fakes/recording_diagnostic_sink.dart';
import '../support/identify_builders.dart';

void main() {
  late AgentRegistry registry;
  late FakeLeafImageAnalyzer analyzer;

  setUp(() {
    registry = AgentRegistry(clock: FakeClock());
    analyzer = FakeLeafImageAnalyzer();
  });

  Future<void> register() => registerDiseaseWorkers(
    registry,
    knowledge: FakeDiseaseKnowledge(),
    analyzer: analyzer,
    preprocessingHash: preprocessingHash,
    diagnostics: RecordingDiagnosticSink(),
  );

  test('registers disease.lookup as ready on the local site', () async {
    await register();
    final found = registry.match(
      'disease.lookup',
      allowedSites: {ExecutionSite.local},
    );
    expect(found, hasLength(1));
    expect(found.single.capabilities.implId, 'disease.lookup.local.v1');
    expect(found.single.worker, isA<DiseaseLookupWorker>());
  });

  test('registers disease.identify as ready on the local site', () async {
    await register();
    final found = registry.match(
      'disease.identify',
      allowedSites: {ExecutionSite.local},
    );
    expect(found, hasLength(1));
    expect(found.single.capabilities.implId, 'disease.identify.local.v1');
    expect(found.single.capabilities.lane, ExecutionLane.vision);
    expect(found.single.worker, isA<DiseaseIdentifyWorker>());
  });

  test(
    'takes the identify worker\'s required model from the analyzer',
    () async {
      analyzer.coverageValue = makeCoverage(modelId: 'another-model');
      await register();

      final found = registry.candidates('disease.identify').single;
      expect(found.capabilities.requiredModels, ['another-model']);
      expect(found.capabilities.requiredPacks, ['croptimum.disease']);
    },
  );

  test('neither operation is offered when only the cloud is allowed', () async {
    await register();
    for (final op in ['disease.lookup', 'disease.identify']) {
      expect(registry.match(op, allowedSites: {ExecutionSite.cloud}), isEmpty);
    }
  });

  test('shows the planner each operation and its ports only', () async {
    await register();
    final catalog = {
      for (final entry in registry.operationCatalog()) entry.op: entry,
    };

    expect(catalog.keys, {'disease.lookup', 'disease.identify'});
    final lookup = catalog['disease.lookup']!;
    expect(lookup.ports, {'aspect': 'text', 'crop': 'text', 'topic': 'text'});
    expect(lookup.requiredPorts, {'crop', 'topic'});
    expect(lookup.payloadType, 'Guidance');
    final identify = catalog['disease.identify']!;
    expect(identify.ports, {'crop': 'text', 'photo': 'artifact'});
    expect(identify.requiredPorts, {'crop', 'photo'});
    expect(identify.payloadType, 'Disease');
  });

  test('registering twice is refused', () async {
    await register();
    await expectLater(
      register(),
      throwsA(
        isA<RegistryException>().having(
          (e) => e.code,
          'code',
          RegistryErrorCode.duplicateImpl,
        ),
      ),
    );
  });

  test('refuses registration after the registry is sealed', () async {
    registry.seal();
    await expectLater(
      register(),
      throwsA(
        isA<RegistryException>().having(
          (e) => e.code,
          'code',
          RegistryErrorCode.sealed,
        ),
      ),
    );
  });

  test(
    'registers nothing when the analyzer cannot describe its model',
    () async {
      analyzer.coverageError = PortException(
        PortErrorCode.unavailable,
        'model missing',
      );

      await expectLater(register(), throwsA(isA<PortException>()));
      expect(registry.candidates('disease.lookup'), isEmpty);
      expect(registry.candidates('disease.identify'), isEmpty);
    },
  );
}
