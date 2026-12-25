import 'dart:async';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final ok = fixture('task-result.weather.ok');

  Future<TaskOutcome> answered(Object? body, {int status = 200}) =>
      runner(FakeTransport([(_) => reply(body, status: status)])).run(task());

  group('request', () {
    test('is the server fixture, with the position rounded', () async {
      final transport = FakeTransport([(_) => reply(ok)]);
      await runner(transport).run(task());

      final sent = transport.sent.single;
      expect(sent.method, 'POST');
      expect(sent.uri.toString(), 'https://cloud.example.test/edge/tasks');
      expect(sent.headers['authorization'], 'Bearer $token');
      expect(sent.headers['content-type'], 'application/json');
      expect(sent.timeout, const Duration(seconds: 21));
      expect(bodyJson(sent), fixture('task-request.weather'));
    });

    test('keeps a path prefix of the base address', () async {
      final transport = FakeTransport([(_) => reply(ok)]);
      final r = CloudTaskRunner(
        transport: transport.send,
        baseAddress: Uri.parse('http://10.0.2.2:8000/api/'),
        tokens: FakeTokens(),
        codecs: const [LocationCodec(), ForecastCodec()],
        implementationVersion: 'edge-1',
        clock: () => now,
      );
      await r.run(task());
      expect(
        transport.sent.single.uri.toString(),
        'http://10.0.2.2:8000/api/edge/tasks',
      );
    });

    test('refuses a base address that is not safe', () {
      for (final address in [
        'http://cloud.example.test',
        'http://192.168.1.4:8000',
        'ftp://localhost',
        'cloud.example.test',
        'https://user:pw@cloud.example.test',
        'https://cloud.example.test?x=1',
      ]) {
        expect(
          () => CloudTaskRunner(
            transport: FakeTransport([]).send,
            baseAddress: Uri.parse(address),
            tokens: FakeTokens(),
            codecs: const [],
            implementationVersion: 'edge-1',
          ),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '$e',
              'text',
              isNot(contains('pw')),
            ),
          ),
          reason: address,
        );
      }
      for (final address in [
        'http://localhost:8000',
        'http://127.0.0.1',
        'http://[::1]:8000',
      ]) {
        CloudTaskRunner(
          transport: FakeTransport([]).send,
          baseAddress: Uri.parse(address),
          tokens: FakeTokens(),
          codecs: const [],
          implementationVersion: 'edge-1',
        );
      }
    });

    test('refuses an input it has no codec for', () async {
      final transport = FakeTransport([(_) => reply(ok)]);
      final outcome = await runner(transport).run(
        task(
          inputs: {'area': const TypedValue(type: ValueType('Area'), value: 3)},
        ),
      );
      expect(outcome.failure!.code, TaskFailureCode.invalidInput);
      expect(transport.sent, isEmpty);
    });
  });

  group('reply', () {
    test('a forecast becomes an outcome', () async {
      final outcome = await answered(ok);

      expect(outcome.status, TaskResultStatus.succeeded);
      expect(outcome.implementationVersion, 'edge-1');
      expect(outcome.correlation.invocationId, 'inv-1');
      expect(outcome.reads.single.key, 'date');
      expect(outcome.payload!.type, forecastValueType);
      expect((outcome.payload!.value as WeatherForecast).rainTenthsMm, 123);
      final evidence = outcome.evidence.single;
      expect(evidence.taskId, 't1');
      expect(evidence.validFrom, DateTime.utc(2026, 12, 25, 18, 30));
      expect(outcome.findings.single.id, 'F1');
      expect(outcome.producedAt, now);
      expect(
        outcome.outputDigest,
        canonicalDigest({
          'payload': ok['payload'],
          'findings': [for (final f in outcome.findings) f.toJson()],
        }),
      );
    });

    test('a result may hold findings alone', () async {
      final outcome = await runner(
        FakeTransport([(_) => reply(fixture('task-result.findings-only'))]),
      ).run(task(op: 'pest.lookup'));
      expect(outcome.status, TaskResultStatus.succeeded);
      expect(outcome.payload, isNull);
      expect(outcome.findings, hasLength(10));
    });

    test('a partial soil result keeps its gaps', () async {
      final outcome = await runner(
        FakeTransport([(_) => reply(fixture('task-result.soil.partial'))]),
      ).run(task(op: 'soil.fertilizer', taskId: 't2'));
      expect(outcome.status, TaskResultStatus.partial);
      expect(outcome.gaps, ['soil.schedule_ambiguous']);
      expect(outcome.payload!.type, const ValueType('SoilFinding'));
      expect(outcome.evidence.every((e) => e.validFrom == null), isTrue);
    });

    test('ok with gaps is partial', () async {
      final outcome = await answered({
        ...ok,
        'gaps': ['weather.rain_not_reported'],
      });
      expect(outcome.status, TaskResultStatus.partial);
    });

    test('unknown fields are ignored', () async {
      final outcome = await answered({...ok, 'colour': 'red'});
      expect(outcome.status, TaskResultStatus.succeeded);
    });

    test('an unknown payload type keeps the findings', () async {
      final outcome = await answered({
        ...ok,
        'payloadType': 'Tide',
        'payload': {'metres': 1.5},
      });
      expect(outcome.status, TaskResultStatus.succeeded);
      expect(outcome.payload, isNull);
      expect(outcome.findings, hasLength(1));
    });

    test('a payload its codec cannot read keeps the findings', () async {
      final outcome = await answered({...ok, 'payload': <String, Object?>{}});
      expect(outcome.status, TaskResultStatus.succeeded);
      expect(outcome.payload, isNull);
      expect(outcome.findings, hasLength(1));
      expect(
        outcome.outputDigest,
        canonicalDigest({
          'payload': null,
          'findings': [for (final f in outcome.findings) f.toJson()],
        }),
      );
    });

    test('is refused when it cannot be accepted', () async {
      final correlation = ok['correlation'] as Map<String, Object?>;
      final changed = {
        'turnId': 'turn-2',
        'revision': 2,
        'taskId': 't2',
        'attempt': 2,
        'requestId': 'other',
        'op': 'weather.other',
        'site': 'local',
        'implId': 'other',
      };
      final bodies = <Object?>[
        for (final MapEntry(:key, :value) in changed.entries)
          {
            ...ok,
            'correlation': {...correlation, key: value},
          },
        'not json',
        '[1]',
        {...ok, 'status': 'great'},
        {...ok, 'payload': <String, Object?>{}, 'findings': <Object?>[]},
        {
          ...ok,
          'payload': {...ok['payload'] as Map, 'extra': 1.5},
        },
        {...ok, 'payloadType': 'Tide', 'findings': <Object?>[]},
      ];
      for (final body in bodies) {
        final outcome = await answered(body);
        expect(
          outcome.failure?.code,
          TaskFailureCode.badResult,
          reason: '$body',
        );
      }
    });

    test('a failed reply keeps its code', () async {
      final fromFixture = await answered(fixture('task-result.failed'));
      expect(fromFixture.failure!.code, TaskFailureCode.unavailable);

      for (final code in TaskErrorCode.values) {
        final outcome = await answered(
          failedReply(code.wireName, retryAfterMs: 1500),
        );
        expect(outcome.failure!.code.name, code.name);
        expect(outcome.failure!.retryable, code.isRetryable);
        expect(outcome.failure!.retryAfter, const Duration(milliseconds: 1500));
        expect(
          outcome.status,
          code == TaskErrorCode.cancelled
              ? TaskResultStatus.cancelled
              : TaskResultStatus.failed,
        );
      }
    });

    test('every other HTTP status is a typed failure', () async {
      const expected = {
        201: TaskFailureCode.badResult,
        302: TaskFailureCode.badResult,
        400: TaskFailureCode.invalidInput,
        403: TaskFailureCode.denied,
        404: TaskFailureCode.badResult,
        409: TaskFailureCode.conflict,
        413: TaskFailureCode.invalidInput,
        429: TaskFailureCode.rateLimited,
        500: TaskFailureCode.unavailable,
        503: TaskFailureCode.unavailable,
      };
      for (final MapEntry(key: status, value: code) in expected.entries) {
        final transport = FakeTransport([
          (_) => reply(
            'secret server text',
            status: status,
            headers: {'retry-after': '7'},
          ),
        ]);
        final outcome = await runner(transport).run(task());
        final failure = outcome.failure!;
        expect(failure.code, code, reason: '$status');
        expect(transport.sent, hasLength(1));
        expect(failure.safeDetail, isNot(contains('secret')));
        expect(
          failure.retryAfter,
          status == 429 ? const Duration(seconds: 7) : null,
        );
        expect(
          failure.retryable,
          code == TaskFailureCode.unavailable ||
              code == TaskFailureCode.rateLimited,
        );
      }
    });
  });

  group('sign-in', () {
    test('a refused token is refreshed once', () async {
      final tokens = FakeTokens();
      final transport = FakeTransport([
        (_) => reply('', status: 401),
        (_) => reply(ok),
      ]);
      final outcome = await runner(transport, tokens: tokens).run(task());
      expect(outcome.status, TaskResultStatus.succeeded);
      expect(tokens.rejected, [token]);
      expect(
        transport.sent.last.headers['authorization'],
        'Bearer new-test-token',
      );
    });

    test('refused twice is auth', () async {
      final transport = FakeTransport([(_) => reply('', status: 401)]);
      final outcome = await runner(transport).run(task());
      expect(outcome.failure!.code, TaskFailureCode.auth);
      expect(transport.sent, hasLength(2));
    });

    test('no token means no call', () async {
      final transport = FakeTransport([(_) => reply(ok)]);
      final outcome = await runner(
        transport,
        tokens: FakeTokens(current: null),
      ).run(task());
      expect(outcome.failure!.code, TaskFailureCode.auth);
      expect(transport.sent, isEmpty);
    });
  });

  group('connection and time', () {
    Never dropped(Sent _) => throw const SocketException('dropped');

    test('a dropped connection resends the same bytes once', () async {
      final transport = FakeTransport([dropped, (_) => reply(ok)]);
      final outcome = await runner(transport).run(task());
      expect(outcome.status, TaskResultStatus.succeeded);
      expect(transport.sent, hasLength(2));
      expect(transport.sent.last.body, transport.sent.first.body);
    });

    test('dropped twice is network', () async {
      final transport = FakeTransport([dropped]);
      final outcome = await runner(transport).run(task());
      expect(outcome.failure!.code, TaskFailureCode.network);
      expect(outcome.failure!.retryable, isTrue);
      expect(transport.sent, hasLength(2));
    });

    test('a passed deadline means no call', () async {
      final transport = FakeTransport([(_) => reply(ok)]);
      final outcome = await runner(transport).run(task(within: Duration.zero));
      expect(outcome.failure!.code, TaskFailureCode.timeout);
      expect(transport.sent, isEmpty);
    });

    test('a transport timeout is timeout, without a resend', () async {
      final transport = FakeTransport([(_) => throw TimeoutException('x')]);
      final outcome = await runner(transport).run(task());
      expect(outcome.failure!.code, TaskFailureCode.timeout);
      expect(transport.sent, hasLength(1));
    });

    test('an oversized reply is a bad result', () async {
      final transport = FakeTransport([(_) => throw const ReplyTooLarge()]);
      final outcome = await runner(transport).run(task());
      expect(outcome.failure!.code, TaskFailureCode.badResult);
    });

    test('cancellation ends a request that is waiting', () async {
      final cancel = Completer<void>();
      final transport = FakeTransport([
        (_) {
          Timer.run(cancel.complete);
          return Completer<HttpReply>().future;
        },
      ]);
      final outcome = await runner(transport)
          .run(task(cancellation: cancel.future));
      expect(outcome.status, TaskResultStatus.cancelled);
      expect(outcome.failure!.code, TaskFailureCode.cancelled);
    });

    test('an already cancelled task makes no call', () async {
      final transport = FakeTransport([(_) => reply(ok)]);
      final outcome = await runner(transport)
          .run(task(cancellation: Future<void>.value()));
      expect(outcome.status, TaskResultStatus.cancelled);
      expect(transport.sent, isEmpty);
    });

    // The phone's clock is two hours behind the server's.
    const skewed = {'date': 'Fri, 25 Dec 2026 08:30:00 GMT'};
    HttpReply early(Sent _) => reply(failedReply('timeout'), headers: skewed);

    test('an early timeout from clock skew is resent', () async {
      final transport = FakeTransport([
        early,
        (_) => reply(ok, headers: skewed),
      ]);
      final r = runner(transport);
      final outcome = await r.run(task());

      expect(outcome.status, TaskResultStatus.succeeded);
      expect(transport.sent, hasLength(2));
      expect(
        bodyJson(transport.sent.last)['deadlineAt'],
        '2026-12-25T08:30:20.500Z',
      );

      // The next task is right the first time.
      await r.run(task());
      expect(
        bodyJson(transport.sent.last)['deadlineAt'],
        '2026-12-25T08:30:20.500Z',
      );
    });

    test('a timeout with a correct clock is not resent', () async {
      final transport = FakeTransport([
        (_) => reply(
          failedReply('timeout'),
          headers: {'date': 'Fri, 25 Dec 2026 06:30:00 GMT'},
        ),
      ]);
      await runner(transport).run(task());
      expect(transport.sent, hasLength(1));
    });

    test('never sends more than three requests', () async {
      final transport = FakeTransport([
        dropped,
        (_) => reply('', status: 401),
        early,
        (_) => reply(ok),
      ]);
      final outcome = await runner(transport).run(task());
      expect(transport.sent, hasLength(3));
      expect(outcome.failure!.code, TaskFailureCode.timeout);
    });
  });

  test('failures hold no question, position or token', () async {
    const question = 'Why are my leaves yellow?';
    final transport = FakeTransport([
      (_) => throw StateError('$question $token'),
    ]);
    final outcome = await runner(transport).run(
      task(
        inputs: {
          'question': const TypedValue(
            type: ValueType('Question'),
            value: question,
          ),
        },
      ),
    );
    expect(outcome.failure!.code, TaskFailureCode.interrupted);
    expect(outcome.failure!.safeDetail, isNot(contains('leaves')));
    expect(outcome.failure!.safeDetail, isNot(contains(token)));
  });
}
