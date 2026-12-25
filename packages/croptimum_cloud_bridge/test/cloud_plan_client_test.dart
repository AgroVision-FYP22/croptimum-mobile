import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'support.dart';

const _lookup = OperationId('disease.lookup');
const _forecast = OperationId('weather.forecast');

/// A good reply to [request] with the given outcome.
Map<String, Object?> _reply(Sent request, Map<String, Object?> outcome) {
  final sent = jsonDecode(utf8.decode(request.body)) as Map<String, Object?>;
  return {
    'v': 1,
    'turnId': sent['turnId'],
    'revision': sent['revision'],
    'requestId': sent['requestId'],
    'emergency': false,
    'producedAt': '2026-12-25T06:30:00.000Z',
    'implementationVersion': 'planner-1',
    ...outcome,
  };
}

Map<String, Object?> _task({
  String id = 't1',
  String op = 'weather.forecast',
  String question = 'Will it rain in Kandy?',
  List<String> dependsOn = const [],
}) => {'id': id, 'op': op, 'question': question, 'dependsOn': dependsOn};

void main() {
  Future<CloudPlan> ask(
    FakeTransport transport, {
    FakeTokens? tokens,
    String? crop,
    void Function()? onConsentRequired,
    Future<void>? cancellation,
  }) =>
      CloudPlanClient(
        transport: transport.send,
        baseAddress: Uri.parse('https://cloud.example.test'),
        tokens: tokens ?? FakeTokens(),
        clock: () => now,
        onConsentRequired: onConsentRequired,
      ).plan(
        turnId: 'turn-1',
        revision: 1,
        requestId: 'req-1',
        question: 'Will it rain?',
        locale: 'en-LK',
        today: '2026-12-25',
        present: const {'question', 'location'},
        askable: const {'question', 'location', 'crop'},
        operations: const {_lookup, _forecast},
        crop: crop,
        deadline: now.add(const Duration(seconds: 10)),
        cancellation: cancellation ?? Completer<void>().future,
      );

  FakeTransport answering(Map<String, Object?> outcome) =>
      FakeTransport([(request) => reply(_reply(request, outcome))]);

  Matcher fails(TaskFailureCode code) =>
      throwsA(isA<CloudFailure>().having((f) => f.code, 'code', code));

  test('sends names of inputs, never their values', () async {
    final transport = answering({
      'tasks': [_task()],
    });

    await ask(transport);

    final sent = transport.sent.single;
    expect(sent.uri.path, '/edge/plans');
    expect(sent.headers['authorization'], 'Bearer $token');
    expect(jsonDecode(utf8.decode(sent.body)), {
      'v': 1,
      'turnId': 'turn-1',
      'revision': 1,
      'requestId': 'req-1',
      'deadlineAt': '2026-12-25T06:30:10.000Z',
      'question': 'Will it rain?',
      'locale': 'en-LK',
      'today': '2026-12-25',
      'inputs': ['question', 'location'],
      'operations': ['disease.lookup', 'weather.forecast'],
    });
  });

  test('sends a crop only when it is given', () async {
    final transport = answering({'declined': true});
    await ask(transport, crop: 'tomato');
    expect(utf8.decode(transport.sent.single.body), contains('"tomato"'));
  });

  test('reads tasks, and ignores fields it does not know', () async {
    final plan = await ask(
      answering({
        'tasks': [
          _task(),
          _task(
            id: 't2',
            op: 'disease.lookup',
            question: 'What is blight?',
            dependsOn: ['t1'],
          ),
        ],
        'emergency': true,
        'usage': {'modelCalls': 1},
      }),
    );

    expect(plan.emergency, isTrue);
    final tasks = (plan as CloudPlanTasks).tasks;
    expect([for (final t in tasks) t.operation], [_forecast, _lookup]);
    expect(tasks.last.question, 'What is blight?');
    expect(tasks.last.dependsOn, {'t1'});
  });

  test('reads a missing input and a refusal', () async {
    final missing = await ask(answering({'missing': 'crop'}));
    expect((missing as CloudPlanNeedsInput).input, 'crop');
    expect(await ask(answering({'declined': true})), isA<CloudPlanDeclined>());
  });

  group('refuses', () {
    final bad = <String, Map<String, Object?>>{
      'no outcome': {},
      'two outcomes': {
        'tasks': [_task()],
        'missing': 'crop',
      },
      'a reply to another turn': {
        'turnId': 'turn-2',
        'tasks': [_task()],
      },
      'a reply to another request': {
        'requestId': 'req-2',
        'tasks': [_task()],
      },
      'no tasks': {'tasks': <Object>[]},
      'nine tasks': {
        'tasks': [for (var i = 1; i <= 9; i++) _task(id: 't$i')],
      },
      'an operation that was not offered': {
        'tasks': [_task(op: 'soil.fertilizer')],
      },
      'the same id twice': {
        'tasks': [_task(), _task()],
      },
      'an id of another form': {
        'tasks': [_task(id: 'x')],
      },
      'an unknown dependency': {
        'tasks': [
          _task(dependsOn: ['t2']),
        ],
      },
      'a task that needs itself': {
        'tasks': [
          _task(dependsOn: ['t1']),
        ],
      },
      'an empty question': {
        'tasks': [_task(question: ' ')],
      },
      'a very long question': {
        'tasks': [_task(question: 'a' * 2001)],
      },
      'an input the phone does not know': {'missing': 'password'},
      'a wrong shape': {'tasks': 'none'},
    };
    for (final MapEntry(key: name, value: outcome) in bad.entries) {
      test(name, () async {
        await expectLater(
          ask(answering(outcome)),
          fails(TaskFailureCode.badResult),
        );
      });
    }
  });

  test('an error in the reply is a failure with its code', () async {
    await expectLater(
      ask(
        answering({
          'error': {'code': 'unavailable'},
        }),
      ),
      fails(TaskFailureCode.unavailable),
    );
  });

  test('a server without the route is told apart from a bad reply', () async {
    await expectLater(
      ask(FakeTransport([(_) => reply(const {}, status: 404)])),
      fails(TaskFailureCode.unsupported),
    );
  });

  test('a dropped connection is sent once more with the same bytes', () async {
    final transport = FakeTransport([
      (_) => throw const SocketException('lost'),
      (request) => reply(_reply(request, {'declined': true})),
    ]);
    await ask(transport);
    expect(transport.sent, hasLength(2));
    expect(transport.sent.first.body, transport.sent.last.body);
  });

  test('missing consent and cancelling are reported', () async {
    var asked = 0;
    await expectLater(
      ask(
        FakeTransport([
          (_) => reply(const {'code': 'consent_required'}, status: 403),
        ]),
        onConsentRequired: () => asked++,
      ),
      fails(TaskFailureCode.denied),
    );
    expect(asked, 1);
    await expectLater(
      ask(answering({'declined': true}), cancellation: Future.value()),
      fails(TaskFailureCode.cancelled),
    );
  });
}
