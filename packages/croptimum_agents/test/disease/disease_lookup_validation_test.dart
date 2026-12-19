import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_disease_knowledge.dart';
import '../fakes/recording_diagnostic_sink.dart';
import '../support/builders.dart';

void main() {
  late FakeDiseaseKnowledge knowledge;
  late DiseaseLookupWorker worker;

  setUp(() {
    knowledge = FakeDiseaseKnowledge();
    worker = DiseaseLookupWorker(
      knowledge: knowledge,
      diagnostics: RecordingDiagnosticSink(),
    );
  });

  Future<Map<String, String>> issuesOf(TaskRequest request) async {
    final result = await worker.validateRequest(request);
    expect(result.ok, result.issues.isEmpty);
    return {for (final issue in result.issues) issue.path: issue.code};
  }

  test('accepts a topic and a crop', () async {
    expect(await issuesOf(lookupRequest()), isEmpty);
  });

  test('accepts every aspect', () async {
    for (final aspect in LookupAspect.values) {
      expect(
        await issuesOf(lookupRequest(aspect: aspect.wireName)),
        isEmpty,
        reason: aspect.wireName,
      );
    }
  });

  test('rejects a request for another operation', () async {
    expect(await issuesOf(lookupRequest(op: 'disease.identify')), {
      'correlation.op': 'wrong_operation',
    });
  });

  test('rejects a missing topic', () async {
    expect(await issuesOf(lookupRequest(topic: null)), {
      'inputs.topic': 'missing_input',
    });
  });

  test('rejects a topic that is blank after trimming', () async {
    expect(await issuesOf(lookupRequest(topic: '  \n\t ')), {
      'inputs.topic': 'invalid_value',
    });
  });

  test('accepts a topic with surrounding whitespace', () async {
    expect(await issuesOf(lookupRequest(topic: '  early blight ')), isEmpty);
  });

  test('rejects a missing crop', () async {
    expect(await issuesOf(lookupRequest(crop: null)), {
      'inputs.crop': 'missing_input',
    });
  });

  test('rejects a topic or crop that is not text', () async {
    final photo = ArtifactInput(
      ArtifactRef(id: 'a1', sha256: 'b' * 64, mime: 'image/jpeg', bytes: 10),
    );
    final request = lookupRequest(
      topic: null,
      crop: null,
      extra: {'topic': photo, 'crop': photo, 'aspect': photo},
    );
    expect(await issuesOf(request), {
      'inputs.topic': 'wrong_input_type',
      'inputs.crop': 'wrong_input_type',
      'inputs.aspect': 'wrong_input_type',
    });
  });

  test('rejects a crop that is not supported', () async {
    expect(await issuesOf(lookupRequest(crop: 'maize')), {
      'inputs.crop': 'invalid_value',
    });
  });

  test('rejects a crop spelled with the wrong case', () async {
    expect(await issuesOf(lookupRequest(crop: 'Tomato')), {
      'inputs.crop': 'invalid_value',
    });
  });

  test('rejects an aspect that is not known', () async {
    expect(await issuesOf(lookupRequest(aspect: 'dosage')), {
      'inputs.aspect': 'invalid_value',
    });
  });

  test('rejects a port the operation does not declare', () async {
    final request = lookupRequest(extra: {'photo': TextInput('x')});
    expect(await issuesOf(request), {'inputs.photo': 'unknown_port'});
  });

  test('reports every problem at once', () async {
    final request = lookupRequest(
      topic: null,
      crop: 'maize',
      aspect: 'dosage',
      extra: {'zeta': TextInput('x'), 'alpha': TextInput('x')},
    );
    final result = await worker.validateRequest(request);
    expect(
      [for (final issue in result.issues) issue.path],
      [
        'inputs.alpha',
        'inputs.zeta',
        'inputs.topic',
        'inputs.crop',
        'inputs.aspect',
      ],
    );
  });

  group('executeTask', () {
    Future<TaskResult> run(TaskRequest request) async {
      final result = await worker.executeTask(request, TestContext().context);
      expectContractValid(result);
      expect(knowledge.calls, isEmpty, reason: 'no port call');
      return result;
    }

    test('fails a missing topic with the port as the field', () async {
      final result = await run(lookupRequest(topic: null));
      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.invalidInput);
      expect(result.error?.field, 'topic');
      expect(result.gaps, isEmpty);
    });

    test('fails an unsupported crop with the crop as the field', () async {
      final result = await run(lookupRequest(crop: 'maize'));
      expect(result.error?.code, TaskErrorCode.invalidInput);
      expect(result.error?.field, 'crop');
    });

    test('fails an invalid aspect with the aspect as the field', () async {
      final result = await run(lookupRequest(aspect: 'dosage'));
      expect(result.error?.field, 'aspect');
    });

    test('names the first problem when there are several', () async {
      final result = await run(lookupRequest(topic: null, crop: 'maize'));
      expect(result.error?.field, 'topic');
    });

    test('fails another operation as unsupported, naming the path', () async {
      final result = await run(lookupRequest(op: 'disease.identify'));
      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.unsupported);
      expect(result.error?.field, 'correlation.op');
    });

    test(
      'fails another operation as unsupported even with bad inputs',
      () async {
        final result = await run(
          lookupRequest(op: 'disease.identify', topic: null, crop: 'maize'),
        );
        expect(result.error?.code, TaskErrorCode.unsupported);
      },
    );

    test('fails a blank topic with the topic as the field', () async {
      final result = await run(lookupRequest(topic: ' \t\n '));
      expect(result.error?.code, TaskErrorCode.invalidInput);
      expect(result.error?.field, 'topic');
      expect(result.gaps, isEmpty);
    });

    test('rejects an unknown port', () async {
      final result = await run(lookupRequest(extra: {'photo': TextInput('x')}));
      expect(result.error?.field, 'photo');
    });

    test('echoes the correlation and uses the plain version', () async {
      final request = lookupRequest(topic: null);
      final result = await run(request);
      expect(result.correlation.toJson(), request.correlation.toJson());
      expect(result.implementationVersion, 'disease.lookup.local.v1');
    });
  });
}
