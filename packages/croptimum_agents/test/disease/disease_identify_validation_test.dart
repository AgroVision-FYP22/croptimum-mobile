import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/identify_builders.dart';
import '../support/identify_rig.dart';

void main() {
  late IdentifyRig rig;

  setUp(() => rig = IdentifyRig());

  Future<Map<String, String>> issuesOf(TaskRequest request) async {
    final result = await rig.worker.validateRequest(request);
    expect(result.ok, result.issues.isEmpty);
    return {for (final issue in result.issues) issue.path: issue.code};
  }

  final textPhoto = <String, TaskInput>{'photo': TextInput('a photo')};

  group('validateRequest', () {
    test('accepts a photo and each supported crop', () async {
      for (final crop in Crop.values) {
        expect(
          await issuesOf(identifyRequest(crop: crop.wireName)),
          isEmpty,
          reason: crop.wireName,
        );
      }
    });

    test('rejects a request for another operation', () async {
      expect(await issuesOf(identifyRequest(op: 'disease.lookup')), {
        'correlation.op': 'wrong_operation',
      });
    });

    test('rejects a missing photo', () async {
      expect(await issuesOf(identifyRequest(photo: false)), {
        'inputs.photo': 'missing_input',
      });
    });

    test('rejects a photo that is not an artifact', () async {
      expect(await issuesOf(identifyRequest(extra: textPhoto)), {
        'inputs.photo': 'wrong_input_type',
      });
    });

    test('rejects a missing crop', () async {
      expect(await issuesOf(identifyRequest(crop: null)), {
        'inputs.crop': 'missing_input',
      });
    });

    test('rejects a crop that is not text', () async {
      final request = identifyRequest(
        crop: null,
        extra: {'crop': ArtifactInput(makePhoto())},
      );
      expect(await issuesOf(request), {'inputs.crop': 'wrong_input_type'});
    });

    test('rejects a crop that is not a supported crop name', () async {
      for (final crop in ['wheat', 'Tomato', ' tomato', 'TOMATO']) {
        expect(await issuesOf(identifyRequest(crop: crop)), {
          'inputs.crop': 'invalid_value',
        }, reason: crop);
      }
    });

    test('rejects an unknown port, which includes a text hypothesis', () async {
      final request = identifyRequest(
        extra: {'topic': TextInput('late blight')},
      );
      expect(await issuesOf(request), {'inputs.topic': 'unknown_port'});
    });

    test('lists every problem, in a stable order', () async {
      final request = identifyRequest(
        photo: false,
        crop: 'wheat',
        op: 'disease.lookup',
        extra: {'zeta': TextInput('x'), 'alpha': TextInput('y')},
      );
      final result = await rig.worker.validateRequest(request);

      expect(
        [for (final issue in result.issues) issue.path],
        [
          'correlation.op',
          'inputs.alpha',
          'inputs.zeta',
          'inputs.photo',
          'inputs.crop',
        ],
      );
    });

    test('calls no port', () async {
      await issuesOf(identifyRequest(photo: false));
      await issuesOf(identifyRequest());

      expect(rig.calls, isEmpty);
    });
  });

  group('executeTask on an invalid request', () {
    Future<TaskResult> failing(TaskRequest request) async {
      final result = await rig.run(request: request);
      expect(result.status, TaskStatus.failed);
      expect(result.payload, isNull);
      expect(result.evidence, isEmpty);
      expect(rig.calls, isEmpty, reason: 'no port is called');
      return result;
    }

    test('a missing photo names the photo port', () async {
      final result = await failing(identifyRequest(photo: false));
      expect(result.error!.code, TaskErrorCode.invalidInput);
      expect(result.error!.field, 'photo');
    });

    test('a photo that is not an artifact names the photo port', () async {
      final result = await failing(identifyRequest(extra: textPhoto));
      expect(result.error!.code, TaskErrorCode.invalidInput);
      expect(result.error!.field, 'photo');
    });

    test('a missing crop names the crop port', () async {
      final result = await failing(identifyRequest(crop: null));
      expect(result.error!.code, TaskErrorCode.invalidInput);
      expect(result.error!.field, 'crop');
    });

    test('an unsupported crop name names the crop port', () async {
      final result = await failing(identifyRequest(crop: 'wheat'));
      expect(result.error!.code, TaskErrorCode.invalidInput);
      expect(result.error!.field, 'crop');
    });

    test('an unknown port names that port', () async {
      final result = await failing(
        identifyRequest(extra: {'topic': TextInput('late blight')}),
      );
      expect(result.error!.code, TaskErrorCode.invalidInput);
      expect(result.error!.field, 'topic');
    });

    test('another operation is unsupported, whatever else is wrong', () async {
      final result = await failing(
        identifyRequest(op: 'disease.lookup', photo: false, crop: 'wheat'),
      );
      expect(result.error!.code, TaskErrorCode.unsupported);
      expect(result.error!.field, 'correlation.op');
    });

    test('names the first problem when there are several', () async {
      final result = await failing(identifyRequest(photo: false, crop: null));
      expect(result.error!.field, 'photo');
    });
  });
}
