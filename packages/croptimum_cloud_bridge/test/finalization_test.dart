import 'dart:async';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_cloud_bridge/src/finalization_board.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'support.dart';

const _question =
    'Will it rain tomorrow, and how much urea does my bush bean need?';

/// The blackboard of the server's request fixture, as the phone holds it.
final _request = fixture('finalization-request');
final _wireTasks = (_request['tasks']! as List).cast<Map<String, Object?>>();

const _codecs = <ValueCodec>[
  LocationCodec(),
  MapCodec(ValueType('Forecast')),
  MapCodec(ValueType('SoilFinding')),
  MapCodec(ValueType('FertilizerConditions')),
  MapCodec(ValueType('Area')),
];

/// The accepted result of a fixture task.
TaskOutcome _outcome(Map<String, Object?> wire) {
  final result = wire['result']! as Map<String, Object?>;
  final correlation = Correlation.fromJson(result['correlation']);
  return TaskOutcome(
    correlation: TaskCorrelation(
      turnId: correlation.turnId,
      revision: correlation.revision,
      taskId: correlation.taskId,
      invocationId: 'inv',
      requestId: correlation.requestId,
      attempt: correlation.attempt,
      operationId: OperationId(correlation.op),
      implementationId: correlation.implId,
      site: correlation.site,
      inputDigest: 'digest',
      contractVersion: 1,
      policyVersion: 'p1',
    ),
    status: TaskResultStatus.succeeded,
    payload: TypedValue(
      type: ValueType(result['payloadType']! as String),
      value: result['payload']! as Map<String, Object?>,
    ),
    findings: [
      for (final finding in result['findings']! as List)
        Finding.fromJson(finding),
    ],
    evidence: [
      for (final reference in result['evidence']! as List)
        EvidenceReference.fromJson(reference),
    ],
    outputDigest: 'digest',
    producedAt: DateTime.parse(result['producedAt']! as String),
    implementationVersion: result['implementationVersion']! as String,
  );
}

final _turnInputs = <String, TypedValue>{
  'location': TypedValue(
    type: locationValueType,
    value: GeoLocation(latitude: 7.29061, longitude: 80.63372),
  ),
  'date': const TypedValue(type: dateValueType, value: '2026-12-26'),
  'crop': const TypedValue(type: ValueType('Crop'), value: 'bean'),
  'fertilizer_conditions': const TypedValue(
    type: ValueType('FertilizerConditions'),
    value: <String, Object?>{'growthHabit': 'bush'},
  ),
  'area': const TypedValue(
    type: ValueType('Area'),
    value: <String, Object?>{'amountTenths': 20, 'unit': 'acre'},
  ),
  'pest_name': const TypedValue(type: ValueType('PestName'), value: 'aphids'),
  'photo': const TypedValue(
    type: ValueType('Photo'),
    value: '/private/leaf.jpg',
  ),
};

/// Ports by task, each bound to a turn input.
const _bindings = {
  't1': {'location': 'location', 'date': 'date'},
  't2': {
    'crop': 'crop',
    'conditions': 'fertilizer_conditions',
    'area': 'area',
    'photo': 'photo',
  },
  't3': {'name': 'pest_name'},
};

final _plan = ValidatedPlan(
  turn: ResolvedTurn(
    turnId: 'turn-1',
    revision: 1,
    mode: ExecutionMode.hybrid,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local, ExecutionSite.cloud},
    permissions: const ExecutionPermissions(allowCloudDelegation: true),
    policyVersion: 'p1',
  ),
  catalogVersion: 1,
  tasks: [
    for (final wire in _wireTasks)
      ValidatedTask(
        id: wire['taskId']! as String,
        operationId: OperationId(wire['op']! as String),
        inputs: {
          for (final entry in _bindings[wire['taskId']]!.entries)
            entry.key: InputBinding(
              sourceKind: InputSourceKind.turnInput,
              sourceId: entry.value,
              valueType: _turnInputs[entry.value]!.type,
            ),
        },
        dependencies: (wire['dependsOn']! as List).cast<String>(),
        optional: false,
      ),
  ],
);

final _snapshot = WorkflowSnapshot(
  turnId: 'turn-1',
  revision: 1,
  sequence: 1,
  tasks: [
    for (final wire in _wireTasks)
      TaskRecordSnapshot(
        taskId: wire['taskId']! as String,
        state: wire['result'] == null ? TaskState.failed : TaskState.succeeded,
        dependencies: const [],
        consumedInputs: const [],
        // A reason in words, which must stay on the phone.
        blockedReason: wire['result'] == null ? 'near 7.29061' : null,
      ),
  ],
  acceptedResults: {
    for (final wire in _wireTasks)
      if (wire['result'] != null) wire['taskId']! as String: _outcome(wire),
  },
);

CloudFinalizationClient _client(
  FakeTransport transport, {
  FakeTokens? tokens,
  void Function()? onConsentRequired,
}) => CloudFinalizationClient(
  transport: transport.send,
  baseAddress: Uri.parse('https://cloud.example.test'),
  tokens: tokens ?? FakeTokens(),
  codecs: _codecs,
  onConsentRequired: onConsentRequired,
  clock: () => now,
);

Future<FinalizationReply> _finalize(
  CloudFinalizationClient client, {
  int revisionsLeft = 1,
  Future<void>? cancellation,
}) => client.finalize(
  snapshot: _snapshot,
  plan: _plan,
  turnInputs: _turnInputs,
  question: _question,
  locale: 'en-LK',
  requestId: 'fin-1',
  revisionsLeft: revisionsLeft,
  deadline: DateTime.utc(2026, 12, 25, 6, 31),
  cancellation: cancellation ?? Completer<void>().future,
);

Map<String, Object?> _answer(String name) =>
    fixture('finalization-response.$name');

Matcher _fails(TaskFailureCode code) => throwsA(
  isA<CloudFailure>()
      .having((f) => f.code, 'code', code)
      .having((f) => '$f', 'text', isNot(contains('urea'))),
);

void main() {
  test("the request is the server's request fixture", () async {
    final transport = FakeTransport([(_) => reply(_answer('pass'))]);

    await _finalize(_client(transport));

    final sent = transport.sent.single;
    expect(sent.uri.path, '/edge/finalizations');
    expect(sent.headers['authorization'], 'Bearer $token');
    // The pest gap is a code from the phone, not the fixture's own words.
    final expected = {
      ..._request,
      'tasks': [
        for (final task in _wireTasks)
          if (task['gap'] == null) task else {...task, 'gap': 'pest.failed'},
      ],
    };
    expect(bodyJson(sent), expected);
    expect('${bodyJson(sent)}', isNot(contains('leaf.jpg')));
  });

  test('gaps are named after the agent, and only wire fields are sent', () {
    final forecast = _outcome(_wireTasks.first);
    final partial = TaskOutcome(
      correlation: forecast.correlation,
      status: TaskResultStatus.partial,
      payload: forecast.payload,
      gaps: const ['rain_not_reported', 'weather.temperature_missing'],
      evidence: [
        EvidenceReference(
          id: 'E1',
          sourceId: 'open-meteo',
          sourceVersion: 'v1',
          kind: EvidenceKind.forecast,
          locator: 'daily/2026-12-26',
          retrievedAt: DateTime.utc(2026, 12, 25, 6, 0, 0, 0, 123),
          freshness: Freshness.current,
          taskId: 't1',
          sha256: 'a' * 64,
          validFrom: DateTime.utc(2026, 12, 25),
          region: '7.29061,80.63372',
        ),
      ],
      outputDigest: 'digest',
      producedAt: DateTime.utc(2026, 12, 25),
      implementationVersion: 'local-1',
    );
    final failed = TaskOutcome(
      correlation: _outcome(_wireTasks[1]).correlation,
      status: TaskResultStatus.failed,
      failure: const TaskFailure(
        code: TaskFailureCode.rateLimited,
        retryable: true,
      ),
      producedAt: DateTime.utc(2026, 12, 25),
      implementationVersion: 'edge-1',
    );

    final tasks = boardTasks(
      snapshot: WorkflowSnapshot(
        turnId: 'turn-1',
        revision: 1,
        sequence: 1,
        tasks: [
          for (final (id, state) in const [
            ('t1', TaskState.partial),
            ('t2', TaskState.failed),
            ('t3', TaskState.blocked),
          ])
            TaskRecordSnapshot(
              taskId: id,
              state: state,
              dependencies: const [],
              consumedInputs: const [],
            ),
        ],
        acceptedResults: {'t1': partial, 't2': failed},
      ),
      plan: _plan,
      turnInputs: _turnInputs,
      codecs: {for (final codec in _codecs) codec.type.value: codec},
    );

    final result = tasks[0]['result']! as Map<String, Object?>;
    expect(result['status'], 'partial');
    expect(result['gaps'], [
      'weather.rain_not_reported',
      'weather.temperature_missing',
    ]);
    expect(result['evidence'], [
      {
        'id': 'E1',
        'sourceId': 'open-meteo',
        'sourceVersion': 'v1',
        'kind': 'forecast',
        'locator': 'daily/2026-12-26',
        'retrievedAt': '2026-12-25T06:00:00.000Z',
        'freshness': 'current',
      },
    ]);
    expect(tasks[1]['gap'], 'soil.rate_limited');
    expect(tasks[2]['gap'], 'pest.blocked');
  });

  test('each response fixture is read', () async {
    final pass = await _finalize(
      _client(FakeTransport([(_) => reply(_answer('pass'))])),
    );
    expect(pass, isA<AnswerPassed>());
    pass as AnswerPassed;
    expect(pass.text, 'Rain is expected tomorrow.');
    expect(pass.sources, [(source: 'DOA Pesticide Recommendations', page: 12)]);
    expect(pass.partial, isFalse);

    final revise = await _finalize(
      _client(FakeTransport([(_) => reply(_answer('revise'))])),
    );
    expect((revise as AnswerRevise).taskIds, {'t2'});

    final abstain = await _finalize(
      _client(FakeTransport([(_) => reply(_answer('abstain'))])),
    );
    expect((abstain as AnswerAbstain).safeReason, startsWith('I could not'));

    await expectLater(
      _finalize(_client(FakeTransport([(_) => reply(_answer('failed'))]))),
      _fails(TaskFailureCode.unavailable),
    );
  });

  test('unknown fields are ignored', () async {
    final transport = FakeTransport([
      (_) => reply({..._answer('pass'), 'somethingNew': 1}),
    ]);

    expect(await _finalize(_client(transport)), isA<AnswerPassed>());
  });

  group('one stage alone', () {
    Future<UnjudgedDraft> write(Object? answer, [FakeTransport? transport]) =>
        _client(transport ?? FakeTransport([(_) => reply(answer)])).writeDraft(
          snapshot: _snapshot,
          plan: _plan,
          turnInputs: _turnInputs,
          question: _question,
          locale: 'en-LK',
          requestId: 'fin-1',
          deadline: DateTime.utc(2026, 12, 25, 6, 31),
          cancellation: Completer<void>().future,
        );
    Future<CloudRuling> judge(Object? answer, [FakeTransport? transport]) =>
        _client(transport ?? FakeTransport([(_) => reply(answer)])).judgeDraft(
          'Yes, take an umbrella: rain is forecast.',
          snapshot: _snapshot,
          plan: _plan,
          turnInputs: _turnInputs,
          question: _question,
          locale: 'en-LK',
          requestId: 'fin-1',
          deadline: DateTime.utc(2026, 12, 25, 6, 31),
          cancellation: Completer<void>().future,
        );

    test("the requests name it as the server's fixtures do", () async {
      final writing = FakeTransport([(_) => reply(_answer('draft'))]);
      await write(null, writing);
      final judging = FakeTransport([(_) => reply(_answer('judged'))]);
      await judge(null, judging);

      final toWrite = bodyJson(writing.sent.single) as Map;
      expect(toWrite['stage'], fixture('finalization-request.write')['stage']);
      expect(toWrite.containsKey('draft'), isFalse);
      final toJudge = bodyJson(judging.sent.single) as Map;
      for (final field in ['stage', 'draft']) {
        expect(toJudge[field], fixture('finalization-request.judge')[field]);
      }
      expect(toJudge['revisionsLeft'], 0);
    });

    test('a draft and a ruling are read', () async {
      final draft = await write(_answer('draft'));
      expect(draft.text, 'Rain is expected tomorrow.');
      expect(draft.cited, 'Rain is expected tomorrow [F1].');

      final refused = await judge(_answer('judged'));
      expect(refused.passed, isFalse);
      expect(refused.note, startsWith('REJECTED'));
      final passed = await judge({..._answer('pass'), 'judgeNote': 'ok'});
      expect(passed.approvedText, 'Rain is expected tomorrow.');
      expect(passed.note, 'ok');
    });

    test('a server that does not allow it says so', () async {
      final refusal = {
        ..._answer('failed'),
        'error': {'code': 'unsupported', 'field': 'stage'},
      };
      for (final ask in [write, judge]) {
        await expectLater(
          ask(refusal),
          throwsA(
            isA<CloudFailure>()
                .having((f) => f.code, 'code', TaskFailureCode.unsupported)
                .having((f) => f.detail, 'detail', contains('not set to')),
          ),
        );
        await expectLater(
          ask(_answer('failed')),
          _fails(TaskFailureCode.unavailable),
        );
      }
    });

    test('a reply of the other kind is refused', () async {
      await expectLater(
        write(_answer('pass')),
        _fails(TaskFailureCode.badResult),
      );
      for (final name in ['draft', 'revise']) {
        await expectLater(
          judge(_answer(name)),
          _fails(TaskFailureCode.badResult),
        );
      }
      // Unjudged text never counts as an answer.
      await expectLater(
        _finalize(_client(FakeTransport([(_) => reply(_answer('draft'))]))),
        _fails(TaskFailureCode.badResult),
      );
    });
  });

  group('a reply is refused when', () {
    final wrong = <String, Map<String, Object?>>{
      'the version differs': {..._answer('pass'), 'v': 2},
      'the turn differs': {..._answer('pass'), 'turnId': 'turn-2'},
      'the revision differs': {..._answer('pass'), 'revision': 2},
      'the request differs': {..._answer('pass'), 'requestId': 'fin-2'},
      'it has no decision and no error': {..._answer('pass')}
        ..remove('decision')
        ..remove('finalText'),
      'it is a draft without a decision': {..._answer('pass')}
        ..remove('decision'),
      'it has a decision and an error': {
        ..._answer('pass'),
        'error': {'code': 'timeout'},
      },
      'the content is of another decision': {
        ..._answer('pass'),
        'safeReason': 'No.',
      },
      'the answer is missing': {..._answer('pass')}..remove('finalText'),
      'the answer is empty': {..._answer('pass'), 'finalText': ' '},
      'the answer is too long': {..._answer('pass'), 'finalText': 'a' * 20001},
      'it revises a task not sent': {
        ..._answer('revise'),
        'taskIdsToRevise': ['t4'],
      },
      'an abstention has sources': {
        ..._answer('abstain'),
        'citations': _answer('pass')['citations'],
      },
      'a field has another shape': {..._answer('pass'), 'partial': 'no'},
    };

    for (final MapEntry(key: name, value: body) in wrong.entries) {
      test(name, () async {
        await expectLater(
          _finalize(_client(FakeTransport([(_) => reply(body)]))),
          _fails(TaskFailureCode.badResult),
        );
      });
    }

    test('it revises when no revision is left', () async {
      await expectLater(
        _finalize(
          _client(FakeTransport([(_) => reply(_answer('revise'))])),
          revisionsLeft: 0,
        ),
        _fails(TaskFailureCode.badResult),
      );
    });
  });

  test('401 refreshes the token once', () async {
    final tokens = FakeTokens();
    final transport = FakeTransport([
      (_) => reply('', status: 401),
      (_) => reply(_answer('pass')),
    ]);

    await _finalize(_client(transport, tokens: tokens));

    expect(tokens.rejected, [token]);
    expect(
      transport.sent.last.headers['authorization'],
      endsWith('new-test-token'),
    );
    expect(transport.sent.last.body, transport.sent.first.body);
  });

  test('a consent refusal is reported', () async {
    var told = false;
    final transport = FakeTransport([
      (_) => reply({'code': 'consent_required'}, status: 403),
    ]);

    await expectLater(
      _finalize(_client(transport, onConsentRequired: () => told = true)),
      _fails(TaskFailureCode.denied),
    );
    expect(told, isTrue);
  });

  test('503 is unavailable', () async {
    await expectLater(
      _finalize(_client(FakeTransport([(_) => reply('', status: 503)]))),
      _fails(TaskFailureCode.unavailable),
    );
  });

  test('a dropped connection is sent again with the same bytes', () async {
    final transport = FakeTransport([
      (_) => throw const SocketException('lost'),
      (_) => reply(_answer('pass')),
    ]);

    await _finalize(_client(transport));

    expect(transport.sent, hasLength(2));
    expect(transport.sent.last.body, transport.sent.first.body);
  });

  test("an early timeout from a fast server clock is sent again", () async {
    final transport = FakeTransport([
      (_) => reply(
        {
          ..._answer('failed'),
          'error': {'code': 'timeout'},
        },
        headers: {'date': HttpDate.format(now.add(const Duration(hours: 1)))},
      ),
      (_) => reply(_answer('pass')),
    ]);

    await _finalize(_client(transport));

    final deadline = DateTime.parse(
      bodyJson(transport.sent.last)['deadlineAt']! as String,
    );
    expect(deadline.isAfter(now.add(const Duration(hours: 1))), isTrue);
    expect(bodyJson(transport.sent.last)['requestId'], 'fin-1');
  });

  test('a cancelled request is not sent', () async {
    final transport = FakeTransport([(_) => reply(_answer('pass'))]);

    await expectLater(
      _finalize(_client(transport), cancellation: Future<void>.value()),
      _fails(TaskFailureCode.cancelled),
    );
    expect(transport.sent, isEmpty);
  });
}
