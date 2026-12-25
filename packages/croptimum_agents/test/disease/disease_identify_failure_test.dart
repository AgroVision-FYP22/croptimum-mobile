import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/builders.dart';
import '../support/identify_builders.dart';
import '../support/identify_rig.dart';

void main() {
  late IdentifyRig rig;
  late TestContext context;

  setUp(() {
    rig = IdentifyRig();
    context = TestContext();
  });

  /// Runs a request that must produce no payload.
  Future<TaskResult> failing({TestContext? using}) async {
    final result = await rig.run(context: using ?? context);
    expect(result.payload, isNull);
    expect(result.evidence, isEmpty);
    return result;
  }

  void failCall(String call, Object error) {
    switch (call) {
      case 'coverage':
        rig.analyzer.coverageError = error;
      case 'assess':
        rig.analyzer.assessError = error;
      case 'classify':
        rig.analyzer.classifyError = error;
      case 'packInfo':
        rig.knowledge.packInfoError = error;
      case 'subjectForVisualLabel':
        rig.knowledge.subjectError = error;
      case 'passages':
        rig.knowledge.passagesError = error;
      case 'distinction':
        rig.knowledge.distinctionError = error;
      default:
        fail('unknown call $call');
    }
  }

  /// Makes the run reach [call].
  void reach(String call) {
    if (call == 'distinction') {
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.5),
        (lateBlightLabel, 0.4),
      ]);
    }
  }

  const portMapping = {
    PortErrorCode.unavailable: TaskErrorCode.unavailable,
    PortErrorCode.corrupt: TaskErrorCode.badResult,
    PortErrorCode.timeout: TaskErrorCode.timeout,
    PortErrorCode.invalidArgument: TaskErrorCode.interrupted,
  };

  group('a port that throws', () {
    const calls = [
      'coverage',
      'packInfo',
      'assess',
      'classify',
      'subjectForVisualLabel',
      'passages',
      'distinction',
    ];
    for (final call in calls) {
      for (final MapEntry(key: portCode, value: taskCode)
          in portMapping.entries) {
        test(
          '${portCode.wireName} from $call is ${taskCode.wireName}',
          () async {
            reach(call);
            failCall(call, PortException(portCode, 'details'));
            final result = await failing();

            expect(result.status, TaskStatus.failed);
            expect(result.error!.code, taskCode);
          },
        );
      }
    }

    test(
      'only invalid_argument is reported, and without its message',
      () async {
        for (final code in PortErrorCode.values) {
          failCall('classify', PortException(code, 'user text 12345'));
          await failing();
        }

        expect(rig.sink.entries, hasLength(1));
        final entry = rig.sink.entries.single;
        expect(entry.component, 'disease.identify.local.v1');
        expect(entry.event, 'port_invalid_argument');
        expect(entry.requestId, 'req-1');
        expect(entry.errorType, 'PortException');
        expect(entry.toString(), isNot(contains('12345')));
      },
    );

    test('an unexpected exception is interrupted and reported', () async {
      failCall('assess', StateError('private user text'));
      final result = await failing();

      expect(result.error!.code, TaskErrorCode.interrupted);
      final entry = rig.sink.entries.single;
      expect(entry.event, 'unexpected_exception');
      expect(entry.errorType, 'StateError');
      expect(entry.toString(), isNot(contains('private')));
    });

    test('an Error from a port is interrupted, not thrown', () async {
      failCall('classify', ArgumentError('bad'));
      final result = await failing();

      expect(result.error!.code, TaskErrorCode.interrupted);
      expect(rig.sink.entries, hasLength(1));
    });
  });

  group('data from a port that fails validation', () {
    Future<void> expectBadResult() async {
      final result = await failing();
      expect(result.status, TaskStatus.failed);
      expect(result.error!.code, TaskErrorCode.badResult);
      expect(rig.sink.entries, isEmpty, reason: 'not the worker\'s own bug');
    }

    test('a model other than the registered one', () async {
      rig.analyzer.coverageValue = makeCoverage(modelId: 'other-model');
      await expectBadResult();
      expect(rig.analyzer.calls, ['coverage']);
    });

    test('a pack other than the disease pack', () async {
      rig.knowledge.pack = PackInfo(
        packId: 'croptimum.soil',
        packVersion: '9',
        kbVersion: 'kb',
        reviewStatus: ReviewStatus.reviewed,
      );
      await expectBadResult();
      expect(rig.analyzer.calls, ['coverage']);
    });

    test('no scores', () async {
      rig.analyzer.scores = [];
      await expectBadResult();
    });

    test('scores not sorted highest first', () async {
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.2),
        (lateBlightLabel, 0.8),
      ]);
      await expectBadResult();
    });

    test('a repeated label', () async {
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.5),
        (earlyBlightLabel, 0.4),
      ]);
      await expectBadResult();
    });

    test('a label the crop does not have', () async {
      rig.analyzer.scores = labelScores([(potatoBlightLabel, 0.9)]);
      await expectBadResult();
    });

    test('a label with no subject in the pack', () async {
      rig.knowledge.subjectsByLabel.remove(lateBlightLabel);
      await expectBadResult();
    });

    test('a subject of another crop', () async {
      rig.knowledge.subjectsByLabel[earlyBlightLabel] = subject(
        crop: Crop.potato,
      );
      await expectBadResult();
    });

    test('a subject with no visual class', () async {
      rig.knowledge.subjectsByLabel[earlyBlightLabel] = Subject(
        subjectId: 'TOM_EARLY_BLIGHT',
        crop: Crop.tomato,
        displayName: 'Early blight',
        isPest: false,
        isHealthy: false,
        hasVisualClass: false,
      );
      await expectBadResult();
    });

    test('a passage about another subject', () async {
      rig.knowledge.passagesOverride = [
        passage('p9', subjectId: 'TOM_LATE_BLIGHT'),
      ];
      await expectBadResult();
    });

    test('a passage from a section that was not requested', () async {
      rig.knowledge.passagesOverride = [
        passage('p9', section: GuidanceSection.resistantVarieties),
      ];
      await expectBadResult();
    });

    test('passages out of order', () async {
      rig.knowledge.passagesOverride = [
        passage('p2', section: GuidanceSection.prevention),
        passage('p1', section: GuidanceSection.symptoms),
      ];
      await expectBadResult();
    });

    test('a repeated passage', () async {
      rig.knowledge.passagesOverride = [passage('p1'), passage('p1')];
      await expectBadResult();
    });

    test('more passages than the limit', () async {
      rig.knowledge.passagesOverride = [
        for (var i = 1; i <= 7; i++) passage('p$i'),
      ];
      await expectBadResult();
    });

    test('a blank passage', () async {
      rig.knowledge.passagesOverride = [passage('p1', body: '  \n ')];
      await expectBadResult();
    });

    group('in an uncertain answer', () {
      setUp(() {
        reach('distinction');
      });

      test('a distinction for another pair', () async {
        rig.knowledge.distinctionOverride = makeDistinction(
          'TOM_EARLY_BLIGHT',
          'TOM_HEALTHY',
        );
        await expectBadResult();
      });

      test('a distinction with blank text', () async {
        rig.knowledge.distinctionOverride = makeDistinction(
          'TOM_EARLY_BLIGHT',
          'TOM_LATE_BLIGHT',
          text: '   ',
        );
        await expectBadResult();
      });
    });
  });

  group('deadline', () {
    test('passes the time left to the analyzer', () async {
      rig.analyzer.onAssess = () =>
          context.clock.advance(const Duration(seconds: 1));
      await rig.run(context: context);

      expect(rig.analyzer.assessTimeout, const Duration(seconds: 5));
      expect(rig.analyzer.classifyTimeout, const Duration(seconds: 4));
    });

    test(
      'expiring between assess and classify stops before classify',
      () async {
        rig.analyzer.onAssess = () =>
            context.clock.advance(const Duration(seconds: 6));
        final result = await failing();

        expect(result.status, TaskStatus.failed);
        expect(result.error!.code, TaskErrorCode.timeout);
        expect(rig.analyzer.calls, ['coverage', 'assess']);
        expect(rig.knowledge.calls, ['packInfo']);
      },
    );

    test('already expired stops before the first call', () async {
      final expired = TestContext(budget: Duration.zero);
      final result = await failing(using: expired);

      expect(result.error!.code, TaskErrorCode.timeout);
      expect(rig.calls, isEmpty);
    });

    test('expiring during classify is a timeout, not a result', () async {
      rig.analyzer.onClassify = () =>
          context.clock.advance(const Duration(seconds: 6));
      final result = await failing();

      expect(result.error!.code, TaskErrorCode.timeout);
      expect(rig.knowledge.mappedLabels, isEmpty);
    });

    test('expiring while the guidance is read is a timeout', () async {
      rig.knowledge.onPassages = () =>
          context.clock.advance(const Duration(seconds: 6));
      final result = await failing();

      expect(result.error!.code, TaskErrorCode.timeout);
    });

    test('the version string keeps what was learned so far', () async {
      rig.analyzer.onAssess = () =>
          context.clock.advance(const Duration(seconds: 6));
      final result = await failing();

      expect(
        result.implementationVersion,
        'disease.identify.local.v1+test-model@1+0.1.0',
      );
    });
  });

  group('cancellation', () {
    test('before the first call stops at once', () async {
      context.cancel();
      final result = await failing();

      expect(result.status, TaskStatus.cancelled);
      expect(result.error!.code, TaskErrorCode.cancelled);
      expect(rig.calls, isEmpty);
    });

    test('during classify is reported once classify returns', () async {
      rig.analyzer.onClassify = context.cancel;
      final result = await failing();

      expect(result.status, TaskStatus.cancelled);
      expect(rig.analyzer.calls, ['coverage', 'assess', 'classify']);
      expect(rig.knowledge.mappedLabels, isEmpty);
    });

    test('during the guidance lookup discards the findings', () async {
      rig.knowledge.onPassages = context.cancel;
      final result = await failing();

      expect(result.status, TaskStatus.cancelled);
    });

    test('wins over a timeout when both hold', () async {
      rig.analyzer.onAssess = () {
        context.clock.advance(const Duration(seconds: 6));
        context.cancel();
      };
      final result = await failing();

      expect(result.status, TaskStatus.cancelled);
    });

    test('wins over a port failure that follows it', () async {
      rig.analyzer.onClassify = context.cancel;
      rig.analyzer.classifyError = PortException(
        PortErrorCode.unavailable,
        'closed under the call',
      );
      final result = await failing();

      expect(result.status, TaskStatus.cancelled);
      expect(rig.sink.entries, isEmpty);
    });

    test('wins over an unexpected exception and reports nothing', () async {
      rig.analyzer.onAssess = context.cancel;
      rig.analyzer.assessError = StateError('boom');
      final result = await failing();

      expect(result.status, TaskStatus.cancelled);
      expect(rig.sink.entries, isEmpty);
    });
  });
}
