import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_disease_knowledge.dart';
import '../fakes/recording_diagnostic_sink.dart';
import '../support/builders.dart';

void main() {
  late FakeDiseaseKnowledge knowledge;
  late RecordingDiagnosticSink sink;
  late DiseaseLookupWorker worker;

  setUp(() {
    knowledge = FakeDiseaseKnowledge(rows: [passage('p1')]);
    sink = RecordingDiagnosticSink();
    worker = DiseaseLookupWorker(knowledge: knowledge, diagnostics: sink);
  });

  Future<TaskResult> run([TestContext? context]) async {
    final result = await worker.executeTask(
      lookupRequest(),
      (context ?? TestContext()).context,
    );
    expectContractValid(result);
    expect(result.payload, isNull);
    expect(result.evidence, isEmpty);
    return result;
  }

  void failCall(String call, Object error) {
    switch (call) {
      case 'packInfo':
        knowledge.packInfoError = error;
      case 'resolve':
        knowledge.resolveError = error;
      case 'passages':
        knowledge.passagesError = error;
      default:
        fail('unknown call $call');
    }
  }

  const portMapping = {
    PortErrorCode.unavailable: TaskErrorCode.unavailable,
    PortErrorCode.corrupt: TaskErrorCode.badResult,
    PortErrorCode.timeout: TaskErrorCode.timeout,
    PortErrorCode.invalidArgument: TaskErrorCode.interrupted,
  };

  group('a port that throws', () {
    for (final call in ['packInfo', 'resolve', 'passages']) {
      for (final MapEntry(key: portCode, value: taskCode)
          in portMapping.entries) {
        test(
          '${portCode.wireName} from $call is ${taskCode.wireName}',
          () async {
            failCall(call, PortException(portCode, 'details'));
            final result = await run();

            expect(result.status, TaskStatus.failed);
            expect(result.error?.code, taskCode);
            expect(result.gaps, isEmpty);
          },
        );
      }
    }

    test('stops calling ports after the first failure', () async {
      knowledge.resolveError = PortException(PortErrorCode.unavailable);
      await run();
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });

    test('reports only a rejected argument to the sink', () async {
      knowledge.resolveError = PortException(PortErrorCode.unavailable);
      await run();
      knowledge.resolveError = PortException(PortErrorCode.corrupt);
      await run();
      knowledge.resolveError = PortException(PortErrorCode.timeout);
      await run();
      expect(sink.entries, isEmpty);

      knowledge.resolveError = PortException(
        PortErrorCode.invalidArgument,
        'topic was early blight',
      );
      await run();
      final entry = sink.entries.single;
      expect(entry.component, 'disease.lookup.local.v1');
      expect(entry.event, 'port_invalid_argument');
      expect(entry.requestId, 'req-1');
      expect(entry.errorType, 'PortException');
      expect(entry.stackTrace, isNotNull);
    });

    test('names the pack version once the pack has answered', () async {
      knowledge.passagesError = PortException(PortErrorCode.unavailable);
      expect(
        (await run()).implementationVersion,
        'disease.lookup.local.v1+0.1.0',
      );
    });

    test('uses the plain version when the pack never answered', () async {
      knowledge.packInfoError = PortException(PortErrorCode.unavailable);
      expect((await run()).implementationVersion, 'disease.lookup.local.v1');
    });
  });

  group('an unexpected exception', () {
    test('becomes interrupted and is reported without its message', () async {
      knowledge.resolveError = StateError('early blight on my farm');
      final result = await run();

      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.interrupted);
      final entry = sink.entries.single;
      expect(entry.event, 'unexpected_exception');
      expect(entry.errorType, 'StateError');
      expect(entry.requestId, 'req-1');
      expect(entry.stackTrace, isNotNull);
      expect(entry.errorType, isNot(contains('farm')));
    });

    test('is never thrown, whatever the type', () async {
      for (final error in <Object>[
        ArgumentError('x'),
        UnimplementedError('x'),
        const FormatException('x'),
        'a string',
      ]) {
        knowledge.passagesError = error;
        final result = await run();
        expect(result.error?.code, TaskErrorCode.interrupted);
      }
      expect(sink.entries, hasLength(4));
    });

    test('is not retried or hidden behind an empty result', () async {
      knowledge.packInfoError = StateError('x');
      final result = await run();
      expect(result.status, TaskStatus.failed);
      expect(knowledge.calls, ['packInfo']);
    });
  });

  group('the deadline', () {
    test('already expired stops before any port call', () async {
      final result = await run(TestContext(budget: Duration.zero));
      expect(result.error?.code, TaskErrorCode.timeout);
      expect(knowledge.calls, isEmpty);
    });

    test('expiring inside the passage call times out', () async {
      final context = TestContext();
      knowledge.onPassages = () =>
          context.clock.advance(const Duration(seconds: 6));
      final result = await run(context);

      expect(result.status, TaskStatus.failed);
      expect(result.error?.code, TaskErrorCode.timeout);
      expect(knowledge.calls, ['packInfo', 'resolve', 'passages']);
    });

    test('expiring inside pack info stops before resolving', () async {
      final context = TestContext();
      knowledge.onPackInfo = () =>
          context.clock.advance(const Duration(seconds: 6));
      final result = await run(context);

      expect(result.error?.code, TaskErrorCode.timeout);
      expect(knowledge.calls, ['packInfo']);
    });

    test('expiring inside resolve stops before passages', () async {
      final context = TestContext();
      knowledge.onResolve = () =>
          context.clock.advance(const Duration(seconds: 6));
      final result = await run(context);

      expect(result.error?.code, TaskErrorCode.timeout);
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });

    test('is retryable, so the executor may try again', () async {
      final result = await run(TestContext(budget: Duration.zero));
      expect(result.error?.code.isRetryable, isTrue);
    });
  });

  group('cancellation', () {
    test('before the run makes no port call', () async {
      final context = TestContext()..cancel();
      final result = await run(context);

      expect(result.status, TaskStatus.cancelled);
      expect(result.error?.code, TaskErrorCode.cancelled);
      expect(knowledge.calls, isEmpty);
    });

    test('during resolve stops before the passage call', () async {
      final context = TestContext();
      knowledge.onResolve = context.cancel;
      final result = await run(context);

      expect(result.status, TaskStatus.cancelled);
      expect(knowledge.calls, ['packInfo', 'resolve']);
    });

    test('after the last port call discards the answer', () async {
      final context = TestContext();
      knowledge.onPassages = context.cancel;
      final result = await run(context);

      expect(result.status, TaskStatus.cancelled);
      expect(result.payload, isNull);
      expect(knowledge.calls, ['packInfo', 'resolve', 'passages']);
    });

    test('wins over an expired deadline', () async {
      final context = TestContext(budget: Duration.zero)..cancel();
      final result = await run(context);

      expect(result.status, TaskStatus.cancelled);
      expect(result.error?.code, TaskErrorCode.cancelled);
    });

    test('wins over a port error raised after it was requested', () async {
      for (final error in <Object>[
        PortException(PortErrorCode.unavailable),
        PortException(PortErrorCode.invalidArgument),
        StateError('boom'),
      ]) {
        final context = TestContext();
        knowledge.onResolve = context.cancel;
        knowledge.resolveError = error;
        final result = await run(context);

        expect(result.status, TaskStatus.cancelled, reason: '$error');
        expect(result.error?.code, TaskErrorCode.cancelled);
        expect(knowledge.calls.last, 'resolve');
        knowledge.calls.clear();
      }
      expect(sink.entries, isEmpty, reason: 'a cancelled run is not a bug');
    });

    test('is not reported to the sink', () async {
      final context = TestContext()..cancel();
      await run(context);
      expect(sink.entries, isEmpty);
    });
  });
}
