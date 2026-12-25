import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/cloud_access.dart';
import 'package:croptimum_mobile/app/cloud_finalizer.dart';
import 'package:croptimum_mobile/app/cloud_tasks.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:croptimum_mobile/app/execution_settings_store.dart';
import 'package:croptimum_mobile/app/placement_observations.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';
import 'support/cloud_fixtures.dart';

/// Whole questions through the real turn service and executor, with the cloud,
/// the network and the phone faked.
void main() {
  const rain = 'Will it rain tomorrow?';
  const rainAndBlight =
      'Will it rain tomorrow? How do I control early blight on my tomato?';

  late Directory dir;
  late String path;
  late DurableWorkflowStateStore store;
  late FakeCloud server;
  late FakeWeatherHttp weather;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_cloud_');
    path = '${dir.path}${Platform.pathSeparator}workflow.db';
    server = FakeCloud();
    weather = FakeWeatherHttp();
  });

  tearDown(() async {
    await store.close();
    dir.deleteSync(recursive: true);
  });

  /// Set by a test before it builds the service.
  var guide = OnePageGuide();
  LeafPhotoCheck? photoCheck;

  setUp(() {
    guide = OnePageGuide();
    photoCheck = null;
  });

  List<AgentRegistration> agents() => appRegistrations(
    disease: DiseaseServices(
      knowledge: guide,
      diagnostics: const NoDiagnostics(),
      photoCheck: photoCheck,
    ),
    httpGet: weather.get,
  );

  Future<CloudAccess> access({
    UserExecutionSettings? settings,
    bool signedIn = true,
    Duration attemptLimit = cloudAttemptLimit,
    Duration answerLimit = cloudAnswerLimit,
  }) async {
    final session = createAccountSession(
      cloudAddress,
      store: MemoryTokens(signedIn ? 'fake-stored' : null),
      transport: server.send,
    )!;
    await session.restore();
    return CloudAccess(
      session: session,
      settings: MemorySettings(settings ?? cloudOn()),
      transport: server.send,
      baseAddress: Uri.parse(cloudAddress),
      attemptLimit: attemptLimit,
      answerLimit: answerLimit,
    );
  }

  Future<AssistantTurnService> service(
    CloudAccess? cloud, {
    bool online = true,
    SlmInference? model,
    bool answersQuestion = false,
    bool wholePlan = false,
    Duration turnTimeout = const Duration(minutes: 2),
  }) async {
    final registrations = agents();
    store = await openWorkflowStore(path: path, registrations: registrations);
    return AssistantTurnService(
      registrations: registrations,
      store: store,
      inputBuilder: TurnInputBuilder(
        dates: TurnDateReader(),
        locations: TurnLocationResolver(phone: FakePhone(kandy)),
        cropNames: diseaseCropNames,
      ),
      cloud: cloud,
      cloudPhotos: (_) async => photoWithPlace,
      observations: FixedPlacementObservations(networkConnected: online),
      inference: model,
      answersQuestion: answersQuestion,
      wholePlanPrompt: wholePlan ? WholePlanPrompt(appOperations) : null,
      turnTimeout: turnTimeout,
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 20),
    );
  }

  Map<String, ExecutionSite?> sites(AssistantAnswer answer) => {
    for (final task in answer.tasks) task.operation: task.site,
  };

  Future<WorkflowSnapshot> stored(AssistantAnswer answer) =>
      store.readSnapshot(answer.turnId, 1);

  String why(AssistantAnswer a) =>
      '${a.status} ${a.notice} ${a.detail} '
      '${[for (final t in a.tasks) '${t.operation}:${t.summary}']}';

  String photoFile() {
    final file = File('${dir.path}${Platform.pathSeparator}leaf.jpg')
      ..writeAsBytesSync(photoWithPlace);
    return file.path;
  }

  test('a cloud forecast answers the question and passes the Judge', () async {
    final s = await service(await access());

    final answer = await s.ask(const AssistantRequest(question: rain));

    expect(answer.status, AssistantStatus.answered, reason: why(answer));
    expect(answer.text, contains('rain 12.3 mm'));
    expect(answer.text, contains('chance of rain 80%'));
    expect(answer.text, contains('wind 9 km/h'));
    expect(weather.forecastCalls, 0);
    expect(server.attempts, 1);
    expect(sites(answer), {'weather.forecast': ExecutionSite.cloud});
    final result = (await stored(answer)).acceptedResults.values.single;
    expect(result.correlation.implementationId, 'weather.forecast.cloud');
    expect(result.implementationVersion, 'edge-1');
    // The Judge asked for no second try.
    await expectLater(store.readSnapshot(answer.turnId, 2), throwsA(anything));
  });

  group('stays on the phone and sends no task when', () {
    Future<void> check(
      CloudAccess? cloud, {
      bool online = true,
      ExecutionSite? site = ExecutionSite.local,
    }) async {
      final s = await service(cloud, online: online);

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(answer.status, AssistantStatus.answered, reason: why(answer));
      expect(answer.text, contains('3.2 mm'));
      expect(server.tasks, isEmpty);
      expect(sites(answer), {'weather.forecast': site});
    }

    test('there is no backend', () => check(null, site: null));

    test('the switch is off', () async {
      await check(await access(settings: UserExecutionSettings()));
    });

    test('nobody is signed in', () async {
      await check(await access(signedIn: false));
    });

    test('consent is missing', () async {
      final cloud = await access();
      cloud.session.reportConsentNeeded();
      await check(cloud);
    });

    test('the phone is offline', () async {
      await check(await access(), online: false);
    });

    test('the location is not shared', () async {
      await check(await access(settings: cloudOn(location: false)));
    });

    test('the photo is not shared', () async {
      final s = await service(await access(settings: cloudOn(photos: false)));

      final answer = await s.ask(
        AssistantRequest(
          question: 'what is this?',
          pickedCrop: 'tomato',
          photoReference: photoFile(),
        ),
      );

      expect(sites(answer), {'disease.identify': ExecutionSite.local});
      expect(server.tasks, isEmpty);
    });
  });

  group('falls back to the phone in the same turn after', () {
    final failures = <String, CloudStep>{
      '401': (_) => jsonReply(const {}, status: 401),
      '403': (_) => jsonReply(const {}, status: 403),
      '409': (_) => jsonReply(const {}, status: 409),
      '429': (_) => HttpReply(
        statusCode: 429,
        body: const [],
        headers: const {'retry-after': '600'},
      ),
      '503': (_) => jsonReply(const {}, status: 503),
      'a malformed reply': (_) => jsonReply('not a result'),
      'a result of another kind': (call) => jsonReply(<String, Object?>{
        ...weatherReply(call),
        'payloadType': 'Location',
        'payload': {'lat': 7.0, 'lon': 80.0},
      }),
      'a dropped connection': dropConnection,
      'no answer in time': (_) => Completer<HttpReply>().future,
    };

    for (final MapEntry(key: name, value: step) in failures.entries) {
      test(name, () async {
        server.onTask = step;
        final s = await service(
          await access(attemptLimit: const Duration(seconds: 2)),
        );

        final answer = await s.ask(
          const AssistantRequest(question: rainAndBlight),
        );

        expect(answer.status, AssistantStatus.answered, reason: why(answer));
        expect(answer.text, contains('3.2 mm'));
        expect(answer.text, contains(guidePassage));
        // The two tasks may both be on their way. Neither is tried again.
        expect(server.attempts, inInclusiveRange(1, 2));
        expect(sites(answer), {
          'weather.forecast': ExecutionSite.local,
          'disease.lookup': ExecutionSite.local,
        });
        for (final result in (await stored(answer)).acceptedResults.values) {
          expect(result.correlation.implementationId, isNot(endsWith('cloud')));
        }
      });
    }

    test('the next turn tries the cloud again', () async {
      server.onTask = (_) => jsonReply(const {}, status: 503);
      final s = await service(await access());
      await s.ask(const AssistantRequest(question: rain));
      server.onTask = cloudOk;

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(answer.text, contains('12.3 mm'));
    });

    test('a consent refusal is passed to the account', () async {
      server.onTask = (_) =>
          jsonReply(const {'code': 'consent_required'}, status: 403);
      final cloud = await access();
      final s = await service(cloud);

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(answer.text, contains('3.2 mm'));
      expect(cloud.session.state, AccountState.needsConsent);
    });
  });

  test('one task in the cloud and one back on the phone', () async {
    server.onTask = (call) => call.op == 'weather.forecast'
        ? cloudOk(call)
        : jsonReply(const {}, status: 503);
    final s = await service(await access());

    final answer = await s.ask(const AssistantRequest(question: rainAndBlight));

    expect(answer.status, AssistantStatus.answered, reason: why(answer));
    expect(answer.text, contains('rain 12.3 mm'));
    expect(answer.text, contains(guidePassage));
    expect(server.attempts, 2);
    expect(sites(answer), {
      'weather.forecast': ExecutionSite.cloud,
      'disease.lookup': ExecutionSite.local,
    });
    final ids = [
      for (final result in (await stored(answer)).acceptedResults.values)
        result.evidence.first.id.toUpperCase(),
    ];
    expect(ids, ['E1', 'E1']);
  });

  test('independent cloud tasks overlap in time', () async {
    final both = Completer<void>();
    server.onTask = (call) async {
      if (server.tasks.length == 2) both.complete();
      // Neither is answered until the other has arrived.
      await both.future;
      return cloudOk(call);
    };
    final s = await service(
      await access(attemptLimit: const Duration(seconds: 5)),
    );

    final answer = await s.ask(const AssistantRequest(question: rainAndBlight));

    expect(sites(answer), {
      'weather.forecast': ExecutionSite.cloud,
      'disease.lookup': ExecutionSite.cloud,
    });
  });

  test('a task still running when the cloud fails keeps its result', () async {
    final running = Completer<void>();
    final failed = Completer<void>();
    server.onTask = (call) async {
      if (call.op == 'weather.forecast') {
        await running.future;
        failed.complete();
        return jsonReply(const {}, status: 503);
      }
      running.complete();
      await failed.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return cloudOk(call);
    };
    final s = await service(await access());

    final answer = await s.ask(const AssistantRequest(question: rainAndBlight));

    expect(answer.status, AssistantStatus.answered, reason: why(answer));
    expect(answer.text, contains('3.2 mm'));
    expect(answer.text, contains(doseLine));
    expect(sites(answer), {
      'weather.forecast': ExecutionSite.local,
      'disease.lookup': ExecutionSite.cloud,
    });
    expect(server.attempts, 2, reason: 'the failed task was not sent again');
  });

  for (final answering in [false, true]) {
    test('cloud doses are shown word for word and never reach the model '
        '(${answering ? 'answering' : 'rewording'})', () async {
      final seen = <String>[];
      final model = scriptedModel((request) {
        seen.add('${request.instructions}\n${request.input}');
        return switch (request.role) {
          SlmRole.planner => 'not a plan',
          SlmRole.judge => 'PASS',
          SlmRole.synthesizer => 'Remove the lower leaves.',
        };
      });
      final s = await service(
        await access(),
        model: model,
        answersQuestion: answering,
      );

      final answer = await s.ask(
        const AssistantRequest(
          question: 'How do I control early blight on my tomato?',
        ),
      );

      expect(answer.status, AssistantStatus.answered, reason: why(answer));
      expect(answer.text, contains(doseLine));
      expect(sites(answer), {'disease.lookup': ExecutionSite.cloud});
      expect(seen.join('\n'), isNot(contains('32 g')));
      // The answering model did run, on facts without the amounts.
      if (answering) expect(seen.length, greaterThan(1));
    });
  }

  test('a result with findings only is stored and read again', () async {
    final s = await service(await access());
    final answer = await s.ask(
      const AssistantRequest(
        question: 'How do I control early blight on my tomato?',
      ),
    );
    await store.close();
    store = await openWorkflowStore(path: path, registrations: agents());

    final result = (await stored(answer)).acceptedResults.values.single;

    expect(result.payload, isNull);
    expect(result.findings.map((f) => f.text), contains(doseLine));
    expect(result.correlation.site, ExecutionSite.cloud);
  });

  test('a shared photo is sent without its hidden details', () async {
    final s = await service(await access());

    final answer = await s.ask(
      AssistantRequest(
        question: 'what is this?',
        pickedCrop: 'tomato',
        photoReference: photoFile(),
      ),
    );

    expect(sites(answer), {'disease.identify': ExecutionSite.cloud});
    final sent = latin1.decode(server.tasks.single.body);
    expect(sent, contains('Content-Type: image/jpeg'));
    expect(sent, isNot(contains('GPS')));
    expect(sent, isNot(contains('leaf.jpg')));
  });

  test('cancelling the turn cancels the cloud request', () async {
    final sent = Completer<CloudCall>();
    server.onTask = (call) {
      sent.complete(call);
      return Completer<HttpReply>().future;
    };
    final s = await service(await access());
    final asked = s.ask(const AssistantRequest(question: rain));
    final call = await sent.future;
    var cancelled = false;
    unawaited(call.cancel!.then((_) => cancelled = true));

    await s.cancel();
    final answer = await asked;

    expect(answer.status, AssistantStatus.cancelled);
    expect(cancelled, isTrue);
    expect(weather.forecastCalls, 0);
  });

  test('the Planner is shown the same prompt with and without cloud', () async {
    final prompts = <String>[];
    final model = scriptedModel((request) {
      if (request.role != SlmRole.planner) return 'PASS';
      prompts.add('${request.instructions}\n${request.input}');
      return 'not a plan';
    });
    for (final cloud in [null, await access()]) {
      final s = await service(cloud, model: model, wholePlan: true);
      await s.ask(const AssistantRequest(question: rain));
      if (cloud == null) await store.close();
    }

    expect(prompts, hasLength(2));
    expect(server.attempts, 1, reason: 'only the second turn used the cloud');
    expect(prompts[1], prompts[0]);
    final turn = CloudTurn(
      runner: (await access()).taskRunner(codecs: const []),
      signedIn: () => true,
    );
    expect(
      turn.extend(agents()).expand((r) => r.specs),
      orderedEquals(agents().expand((r) => r.specs)),
    );
    expect(
      descriptorsFrom(turn.extend(agents()))
          .where((d) => d.site == ExecutionSite.cloud)
          .map((d) => d.implementationId),
      unorderedEquals([
        'weather.forecast.cloud',
        'disease.identify.cloud',
        'disease.lookup.cloud',
      ]),
    );
  });

  test('signing out turns the switches off', () async {
    final cloud = await access();

    await cloud.session.signOut();
    await pumpEventQueue();

    final kept = await cloud.settings.read();
    expect(kept.preference, ModePreference.mobile);
    expect(kept.sharingPolicy.allowLocation, isFalse);
    expect((await cloud.settingsForTurn()).preference, ModePreference.mobile);
  });

  group('the cloud writes the answer', () {
    const written = 'Rain is expected tomorrow.';
    const askBlight = 'How do I control early blight on my tomato?';

    LeafPhotoCheck check({Object? error}) => LeafPhotoCheck(
      analyzer: OneLabelAnalyzer(error: error),
      photos: (reference) async => leafPhotoArtifact(reference, photoWithPlace),
      preprocessingHash: 'c' * 64,
    );

    List<Map<String, Object?>> board(CloudCall call) =>
        (call.request['tasks']! as List).cast<Map<String, Object?>>();

    Future<String> phoneText(AssistantAnswer answer) async =>
        (await stored(answer)).outcome!.finalText!;

    test('and it is shown with its sources and nothing else', () async {
      server.onFinalize = (call) => writes(
        call,
        written,
        citations: const [
          {'subject': 'a', 'source': 'Open-Meteo'},
          {'subject': 'b', 'source': 'DOA book', 'page': 12},
          {'subject': 'c', 'source': 'DOA book', 'page': 12},
        ],
        partial: true,
      );
      final roles = <SlmRole>[];
      final model = scriptedModel((request) {
        roles.add(request.role);
        return 'not a plan';
      });
      final s = await service(
        await access(),
        model: model,
        answersQuestion: true,
      );

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(answer.status, AssistantStatus.answered, reason: why(answer));
      expect(
        answer.text,
        '$written\n\n'
        'Source: Open-Meteo\n'
        'Source: DOA book, p. 12\n'
        'Some parts could not be confirmed.',
      );
      expect(answer.answeredBy, ExecutionSite.cloud);
      expect(roles, everyElement(SlmRole.planner));
      expect(await phoneText(answer), answer.text);
    });

    test('from findings exactly as they were received', () async {
      late Map<String, Object?> received;
      server.onTask = (call) {
        received = weatherReply(call);
        return jsonReply(received);
      };
      server.onFinalize = (call) => writes(call, written);
      final s = await service(await access());

      await s.ask(const AssistantRequest(question: rain));

      final sent = server.finalizations.single.request;
      final result = board(server.finalizations.single).single['result']!;
      result as Map<String, Object?>;
      expect(jsonEncode(result['findings']), jsonEncode(received['findings']));
      expect(result['payload'], received['payload']);
      expect(result['correlation'], received['correlation']);
      expect(sent['question'], rain);
      expect(sent['revisionsLeft'], 2);
    });

    test('from results of both the phone and the cloud', () async {
      photoCheck = check();
      server.onFinalize = (call) => writes(call, written);
      final s = await service(await access(settings: cloudOn(photos: false)));

      final answer = await s.ask(
        AssistantRequest(
          question: 'Will it rain tomorrow? What is this disease?',
          pickedCrop: 'tomato',
          photoReference: photoFile(),
        ),
      );

      expect(answer.answeredBy, ExecutionSite.cloud, reason: why(answer));
      final sent = server.finalizations.single;
      expect(
        {
          for (final task in board(sent))
            task['op']:
                ((task['result']! as Map)['correlation']! as Map)['site'],
        },
        {'weather.forecast': 'cloud', 'disease.identify': 'local'},
      );
      final body = utf8.decode(sent.body);
      expect(body, isNot(contains('leaf.jpg')));
      expect(body, isNot(contains('"photo"')));
      expect(body, isNot(contains('image/jpeg')));
    });

    test('and a failed task is a gap', () async {
      photoCheck = check(error: StateError('broken model'));
      server.onFinalize = (call) => writes(call, written);
      final s = await service(await access(settings: cloudOn(photos: false)));

      final answer = await s.ask(
        AssistantRequest(
          question: 'Will it rain tomorrow? What is this disease?',
          pickedCrop: 'tomato',
          photoReference: photoFile(),
        ),
      );

      final failed = board(server.finalizations.single)
          .singleWhere((task) => task['op'] == 'disease.identify');
      expect(failed.containsKey('result'), isFalse, reason: why(answer));
      expect(failed['gap'], matches(r'^disease\.[a-z_]+$'));
    });

    test('but not when the location is used and not shared', () async {
      server.onFinalize = (call) => writes(call, written);
      final s = await service(await access(settings: cloudOn(location: false)));

      final answer = await s.ask(
        const AssistantRequest(question: rainAndBlight),
      );

      expect(server.finalizations, isEmpty);
      expect(answer.answeredBy, ExecutionSite.local, reason: why(answer));
      final sent = server.tasks.map((call) => utf8.decode(call.body)).join();
      expect(sent, isNot(contains('7.29')));
      expect(sent, isNot(contains('80.6')));
    });

    test('but not over official products found on the phone', () async {
      guide = OnePageGuide(withProduct: true);
      photoCheck = check();
      server.onFinalize = (call) => writes(call, written);
      final s = await service(await access(settings: cloudOn(photos: false)));

      final answer = await s.ask(
        AssistantRequest(
          question: 'How do I treat this disease?',
          pickedCrop: 'tomato',
          photoReference: photoFile(),
        ),
      );

      expect(server.finalizations, isEmpty);
      expect(answer.text, contains('32 g'), reason: why(answer));
      expect(answer.answeredBy, ExecutionSite.local);
    });

    test('after running again the task it asked for', () async {
      server.onFinalize = (call) => call.request['revision'] == 1
          ? revises(call, [
              for (final task in board(call))
                if (task['op'] == 'disease.lookup') task['taskId']! as String,
            ])
          : writes(call, written);
      final s = await service(await access());

      final answer = await s.ask(
        const AssistantRequest(question: rainAndBlight),
      );

      expect(answer.text, written, reason: why(answer));
      expect(
        server.tasks.map((call) => call.op),
        unorderedEquals([
          'weather.forecast',
          'disease.lookup',
          'disease.lookup',
        ]),
      );
      final sent = [for (final call in server.finalizations) call.request];
      expect(sent.map((r) => r['revisionsLeft']), [2, 1]);
      expect(sent.map((r) => r['requestId']).toSet(), hasLength(2));
    });

    test('unless it keeps asking past the limit', () async {
      server.onFinalize = (call) => revises(call, ['t1']);
      final s = await service(await access());

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(
        server.finalizations.map((call) => call.request['revisionsLeft']),
        [2, 1, 0],
      );
      expect(answer.text, contains('12.3 mm'), reason: why(answer));
      expect(answer.answeredBy, ExecutionSite.local);
    });

    test('or says why it gives none', () async {
      server.onFinalize = (call) => abstains(call, 'Ask your instructor.');
      final s = await service(await access());

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(answer.status, AssistantStatus.abstained);
      expect(answer.text, isNull);
      expect(answer.notice, 'Ask your instructor.');
      expect(answer.answeredBy, ExecutionSite.cloud);
    });

    final failures = <String, CloudStep>{
      'incompatible': (call) => cannotWrite(call, 'incompatible'),
      'an error reply': (call) => cannotWrite(call, 'unavailable'),
      '401': (_) => jsonReply(const {}, status: 401),
      '403': (_) => jsonReply(const {}, status: 403),
      '409': (_) => jsonReply(const {}, status: 409),
      '429': (_) => jsonReply(const {}, status: 429),
      '503': (_) => jsonReply(const {}, status: 503),
      'a malformed reply': (_) => jsonReply('not a decision'),
      'a dropped connection': dropConnection,
      'no answer in time': (_) => Completer<HttpReply>().future,
      'a banned pesticide in the answer': (call) =>
          writes(call, 'Spray paraquat.'),
    };

    for (final MapEntry(key: name, value: step) in failures.entries) {
      test('or the phone writes it after $name', () async {
        server.onFinalize = step;
        final s = await service(
          await access(answerLimit: const Duration(seconds: 2)),
        );

        final answer = await s.ask(const AssistantRequest(question: rain));

        expect(answer.status, AssistantStatus.answered, reason: why(answer));
        expect(answer.text, contains('rain 12.3 mm'));
        expect(answer.text, isNot(contains('paraquat')));
        expect(answer.answeredBy, ExecutionSite.local);
      });
    }

    test('but not when too little of the turn is left', () async {
      server.onFinalize = (call) => writes(call, written);
      final s = await service(
        await access(),
        turnTimeout: const Duration(seconds: 25),
      );

      final answer = await s.ask(const AssistantRequest(question: rain));

      expect(server.finalizations, isEmpty);
      expect(answer.answeredBy, ExecutionSite.local, reason: why(answer));
    });

    test('and cancelling the turn cancels that request', () async {
      final sent = Completer<CloudCall>();
      server.onFinalize = (call) {
        sent.complete(call);
        return Completer<HttpReply>().future;
      };
      final s = await service(await access());
      final asked = s.ask(const AssistantRequest(question: rain));
      final call = await sent.future;
      var cancelled = false;
      unawaited(call.cancel!.then((_) => cancelled = true));

      await s.cancel();
      final answer = await asked;

      expect(answer.status, AssistantStatus.cancelled);
      expect(cancelled, isTrue);
    });

    test('and it is still there when the store is opened again', () async {
      server.onFinalize = (call) => writes(call, written);
      final s = await service(await access());
      final answer = await s.ask(const AssistantRequest(question: askBlight));
      await store.close();
      store = await openWorkflowStore(path: path, registrations: agents());

      expect(await phoneText(answer), written);
    });

    test('but never with the switch off or without a backend', () async {
      server.onFinalize = (call) => writes(call, written);
      for (final cloud in [
        await access(settings: UserExecutionSettings()),
        null,
      ]) {
        final s = await service(cloud);

        final answer = await s.ask(const AssistantRequest(question: rain));

        expect(answer.text, contains('3.2 mm'));
        expect(answer.answeredBy, isNull);
        if (cloud != null) await store.close();
      }
      expect(server.finalizations, isEmpty);
    });
  });

  group('the settings file', () {
    FileExecutionSettingsStore file() =>
        FileExecutionSettingsStore(() async => dir.path);

    setUp(() async {
      store = await openWorkflowStore(path: path, registrations: agents());
    });

    test('keeps what was chosen', () async {
      await file().write(cloudOn(photos: false));

      final read = await file().read();

      expect(read.preference, ModePreference.hybrid);
      expect(read.sharingPolicy.allowLocation, isTrue);
      expect(read.sharingPolicy.allowPhotoUpload, isFalse);
    });

    test('gives the defaults when missing or damaged', () async {
      final missing = await file().read();
      File('${dir.path}/execution_settings.json').writeAsStringSync('{"a":');
      final damaged = await file().read();

      for (final read in [missing, damaged]) {
        expect(read.preference, ModePreference.mobile);
        expect(read.sharingPolicy.allowLocation, isFalse);
        expect(read.sharingPolicy.allowPhotoUpload, isFalse);
      }
    });
  });
}
