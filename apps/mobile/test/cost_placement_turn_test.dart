import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/cloud_access.dart';
import 'package:croptimum_mobile/app/cloud_tasks.dart';
import 'package:croptimum_mobile/app/cost_placement.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:croptimum_mobile/app/link_history_store.dart';
import 'package:croptimum_mobile/app/placement_observations.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';
import 'support/cloud_fixtures.dart';

/// Whole questions with cost placement on: the real service, executor and
/// policy, with the cloud, the network, the phone and its model faked.
void main() {
  const rain = 'Will it rain tomorrow?';
  const hardRain = 'Should I spray tomorrow or wait for the rain?';
  const blight = 'How do I control early blight on my tomato?';
  const rainAndBlight = '$rain $blight';
  const written = 'The cloud wrote this answer.';

  late Directory dir;
  late DurableWorkflowStateStore store;
  late FakeCloud server;
  late FakeWeatherHttp weather;
  late _Phone phone;
  late _MemoryHistory history;
  late List<SlmRole> modelCalls;
  late CostPlacement placement;
  OnePageGuide guide = OnePageGuide();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_cost_');
    server = FakeCloud()..onFinalize = (call) => writes(call, written);
    weather = FakeWeatherHttp();
    phone = _Phone();
    history = _MemoryHistory();
    modelCalls = [];
    guide = OnePageGuide();
  });

  tearDown(() async {
    await store.close();
    dir.deleteSync(recursive: true);
  });

  SlmInference model() => scriptedModel((request) {
    modelCalls.add(request.role);
    return switch (request.role) {
      SlmRole.planner => 'not a plan',
      SlmRole.judge => 'PASS',
      SlmRole.synthesizer => 'The phone wrote this answer.',
    };
  });

  CostPlacement costPlacement({
    Duration planLimit = cloudPlanLimit,
  }) => CostPlacement(
    config: CostPolicyConfig.parse(File(costPolicyAsset).readAsStringSync()),
    router: TurnRouterConfig.parse(File(turnRouterAsset).readAsStringSync()),
    store: history,
    planLimit: planLimit,
  );

  Future<AssistantTurnService> service({
    bool cost = true,
    UserExecutionSettings? settings,
    Duration planLimit = cloudPlanLimit,
    Duration attemptLimit = cloudAttemptLimit,
  }) async {
    final registrations = appRegistrations(
      disease: DiseaseServices(
        knowledge: guide,
        diagnostics: const NoDiagnostics(),
      ),
      httpGet: weather.get,
    );
    store = await openWorkflowStore(
      path: '${dir.path}${Platform.pathSeparator}workflow.db',
      registrations: registrations,
    );
    final session = createAccountSession(
      cloudAddress,
      store: MemoryTokens('fake-stored'),
      transport: server.send,
    )!;
    await session.restore();
    placement = costPlacement(planLimit: planLimit);
    return AssistantTurnService(
      registrations: registrations,
      store: store,
      inputBuilder: TurnInputBuilder(
        dates: TurnDateReader(),
        locations: TurnLocationResolver(phone: FakePhone(kandy)),
        cropNames: diseaseCropNames,
      ),
      cloud: CloudAccess(
        session: session,
        settings: MemorySettings(settings ?? cloudOn()),
        transport: server.send,
        baseAddress: Uri.parse(cloudAddress),
        attemptLimit: attemptLimit,
      ),
      placement: cost ? placement : null,
      cloudPhotos: (_) async => photoWithPlace,
      observations: phone,
      inference: model(),
      answersQuestion: true,
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 20),
    );
  }

  String why(AssistantAnswer a) =>
      '${a.status} ${a.notice} ${a.detail} ${jsonEncode(a.placement)}';

  Future<AssistantAnswer> ask(AssistantTurnService s, String question) async {
    final answer = await s.ask(AssistantRequest(question: question));
    // Every record must be plain JSON.
    jsonEncode(answer.placement);
    return answer;
  }

  Map<String, Object?> part(AssistantAnswer a, String name) =>
      a.placement![name]! as Map<String, Object?>;

  List<Map<String, Object?>> list(AssistantAnswer a, String name) =>
      (a.placement![name]! as List).cast<Map<String, Object?>>();

  List<String> ran(AssistantAnswer a) => [
    for (final attempt in list(a, 'attempts'))
      '${attempt['operation']}@${attempt['site']}',
  ];

  String photoFile() {
    final file = File('${dir.path}${Platform.pathSeparator}leaf.jpg')
      ..writeAsBytesSync(photoWithPlace);
    return file.path;
  }

  Future<WorkflowSnapshot> stored(AssistantAnswer answer) =>
      store.readSnapshot(answer.turnId, 1);

  test('an easy forecast stays on the phone, and the cloud writes', () async {
    final answer = await ask(await service(), rain);

    expect(answer.status, AssistantStatus.answered, reason: why(answer));
    expect(ran(answer), ['weather.forecast@local']);
    expect(server.tasks, isEmpty);
    expect(answer.answeredBy, ExecutionSite.cloud);
    expect(part(answer, 'answer')['site'], 'cloud');
    expect(answer.text, contains(written));
    expect(history.value.at(1.4).questions, 1);
  });

  test('a hard forecast goes to the cloud', () async {
    final answer = await ask(await service(), hardRain);

    expect(answer.placement!['signs'], ['decision']);
    expect(ran(answer), ['weather.forecast@cloud'], reason: why(answer));
    expect(weather.forecastCalls, 0);
  });

  group('a cloud plan', () {
    const ofBlight = 'What controls early blight?';
    HttpReply twoTasks(CloudCall call) => plansReply(call, {
      'tasks': [
        planTask('t1', 'disease.lookup', ofBlight),
        planTask('t2', 'weather.forecast', 'Will it rain?'),
      ],
      'emergency': false,
    });

    test('gives each task its own question', () async {
      server.onPlan = twoTasks;

      final answer = await ask(await service(), rainAndBlight);

      expect(answer.status, AssistantStatus.answered, reason: why(answer));
      expect(answer.planSource, PlanSource.cloudModel);
      expect(part(answer, 'planner')['place'], 'cloud');
      expect(answer.placement!['emergency'], false);
      expect(modelCalls, isNot(contains(SlmRole.planner)));
      final lookup = (await stored(answer)).acceptedResults.values.singleWhere(
        (r) => r.correlation.operationId.value == 'disease.lookup',
      );
      expect(lookup.reads.map((r) => r.key), contains('planQuestion1'));
      expect(utf8.decode(server.finalizations.single.body), contains(ofBlight));
      final sent = server.plans.single.request;
      expect(sent['question'], rainAndBlight);
      expect(sent['inputs'], containsAll(['question', 'location', 'crop']));
      expect(sent['crop'], isNull, reason: 'the crop is not shared');
      expect(utf8.decode(server.plans.single.body), isNot(contains('7.29')));
    });

    test('that lost its connection once is sent again', () async {
      var drops = 2;
      server.onPlan = (call) =>
          drops-- > 0 ? dropConnection(call) : twoTasks(call);

      final answer = await ask(await service(), rainAndBlight);

      expect(answer.planSource, PlanSource.cloudModel, reason: why(answer));
      expect(list(answer, 'lostCalls').single['sentAgain'], true);
      expect({
        for (final p in server.plans) p.request['requestId'],
      }, hasLength(1));
    });

    test('that asks for an input asks the farmer', () async {
      server.onPlan = (call) => plansReply(call, {'missing': 'crop'});

      final answer = await ask(
        await service(),
        'How do I control early blight?',
      );

      expect(answer.status, AssistantStatus.needsInput, reason: why(answer));
      expect(answer.missingSlot, 'crop');
      expect(answer.planSource, PlanSource.cloudModel);
      expect(answer.placement!['planner'], isNotNull);
    });

    test('that declines is not overruled by keywords', () async {
      server.onPlan = (call) => plansReply(call, {'declined': true});

      final answer = await ask(await service(), rain);

      expect(answer.status, AssistantStatus.needsInput, reason: why(answer));
      expect(answer.planSource, PlanSource.cloudModel);
      expect(modelCalls, isEmpty);
      expect(answer.tasks, isEmpty);
    });

    final bad = <String, CloudStep>{
      'a missing route': (_) => jsonReply(const {}, status: 404),
      'no answer in time': (_) => Completer<HttpReply>().future,
      'a malformed reply': (_) => jsonReply('not a plan'),
      'a reply to another request': (call) => plansReply(call, {
        'requestId': 'another',
        'tasks': [planTask('t1', 'weather.forecast', 'Rain?')],
      }),
      'an operation not offered': (call) => plansReply(call, {
        'tasks': [planTask('t1', 'soil.advice', 'Soil?')],
      }),
      'a server failure': (_) => jsonReply(const {}, status: 503),
    };
    for (final MapEntry(key: name, value: step) in bad.entries) {
      test('is replaced by the phone after $name', () async {
        server.onPlan = step;
        final s = await service(planLimit: const Duration(seconds: 2));

        final answer = await ask(s, rain);

        expect(answer.status, AssistantStatus.answered, reason: why(answer));
        expect(answer.planSource, PlanSource.keywords);
        expect(modelCalls, contains(SlmRole.planner));
        expect(part(answer, 'planner')['cloudFailure'], isNotNull);
        final stopped =
            name == 'a server failure' || name == 'no answer in time';
        expect(server.finalizations, stopped ? isEmpty : hasLength(1));
      });
    }

    test('is not asked for again after a missing route', () async {
      final s = await service();
      await ask(s, rain);
      expect(placement.cloudPlansMissing, isTrue);

      final answer = await ask(s, rain);

      expect(server.plans, hasLength(1));
      expect(part(answer, 'startRefused'), contains('hybrid/C'));
    });

    test('is cancelled with the turn', () async {
      final sent = Completer<CloudCall>();
      server.onPlan = (call) {
        sent.complete(call);
        return Completer<HttpReply>().future;
      };
      final s = await service();
      final asked = s.ask(const AssistantRequest(question: rain));
      final call = await sent.future;
      var cancelled = false;
      unawaited(call.cancel!.then((_) => cancelled = true));

      await s.cancel();
      final answer = await asked;

      expect(answer.status, AssistantStatus.cancelled);
      expect(cancelled, isTrue);
      expect(modelCalls, isEmpty);
      expect(answer.placement, isNotNull);
    });
  });

  group('a task the phone could not do', () {
    test('runs once in the cloud', () async {
      weather = FakeWeatherHttp(down: true);

      final answer = await ask(await service(), rain);

      expect(answer.status, AssistantStatus.answered, reason: why(answer));
      expect(ran(answer), ['weather.forecast@local', 'weather.forecast@cloud']);
      expect(list(answer, 'reruns').single['failure'], 'network');
      expect(list(answer, 'reruns').single['keptPhoneResult'], false);
      expect(answer.tasks.single.site, ExecutionSite.cloud);
    });

    test('keeps the phone result when the cloud fails too, without doing '
        'the work again', () async {
      weather = FakeWeatherHttp(down: true);
      server.onTask = (_) => jsonReply(const {}, status: 503);

      final answer = await ask(await service(), rain);

      expect(ran(answer), [
        'weather.forecast@local',
        'weather.forecast@cloud',
      ], reason: why(answer));
      expect(weather.forecastCalls, 1);
      expect(list(answer, 'reruns').single['keptPhoneResult'], true);
      expect(answer.tasks.single.state, TaskState.failed);
      expect(server.attempts, 1);
    });
  });

  test('a partial phone result also stays when the cloud fails', () async {
    guide = _UnknownNames();
    server.onTask = (_) => jsonReply(const {}, status: 503);

    final answer = await ask(await service(), rainAndBlight);

    final lookups = ran(answer).where((r) => r.startsWith('disease.'));
    expect(lookups, [
      'disease.lookup@local',
      'disease.lookup@cloud',
    ], reason: why(answer));
    final result = (await stored(answer)).acceptedResults.values.singleWhere(
      (r) => r.correlation.operationId.value == 'disease.lookup',
    );
    expect(result.status, TaskResultStatus.partial);
    expect(result.correlation.site, ExecutionSite.local);
    expect(result.gaps, contains('disease.unknown_topic'));
  });

  test('on a very slow link the whole turn stays on the phone', () async {
    phone
      ..roundTrip = const Duration(seconds: 1)
      ..upload = 100;

    final answer = await ask(await service(), blight);

    expect(answer.status, AssistantStatus.answered, reason: why(answer));
    expect(answer.placement!['choice'], 'mobile/L');
    expect(part(answer, 'workers')['places'], {'disease': 'phone'});
    expect(server.plans, isEmpty);
    expect(server.tasks, isEmpty);
    expect(server.finalizations, isEmpty);
    expect(answer.answeredBy, ExecutionSite.local);
    expect(history.value.at(100 * 8 / 1e6).questions, 1);
  });

  group('what is not shared', () {
    test('keeps a location task on the phone', () async {
      final s = await service(settings: cloudOn(location: false));

      final answer = await ask(s, hardRain);

      expect(ran(answer), ['weather.forecast@local'], reason: why(answer));
      expect(part(answer, 'workers')['phoneOnly'], ['weather']);
      expect(server.tasks, isEmpty);
    });

    test('keeps a named place out of a cloud plan', () async {
      final s = await service(settings: cloudOn(location: false));

      final answer = await ask(s, 'Will it rain in Jaffna tomorrow?');

      expect(part(answer, 'startRefused'), contains('hybrid/C'));
      expect(server.plans, isEmpty);
    });

    test('keeps a photo task on the phone', () async {
      final s = await service(settings: cloudOn(photos: false));

      final answer = await s.ask(
        AssistantRequest(
          question: 'what is this?',
          pickedCrop: 'tomato',
          photoReference: photoFile(),
        ),
      );

      expect(ran(answer), ['disease.identify@local'], reason: why(answer));
      expect(server.tasks, isEmpty);
      expect(list(answer, 'reruns'), isEmpty);
    });
  });

  group('the phone model is never called with', () {
    final states = <String, void Function(_Phone)>{
      'a low battery': (p) => p.battery = .05,
      'an unknown battery': (p) => p.battery = null,
      'little memory': (p) => p.memory = 100 * 1024 * 1024,
      'a hot phone': (p) => p.thermal = ThermalState.severe,
      'unknown heat': (p) => p.thermal = ThermalState.unavailable,
    };
    for (final MapEntry(key: name, value: set) in states.entries) {
      test(name, () async {
        set(phone);
        server.onFinalize = (_) => jsonReply(const {}, status: 503);

        final answer = await ask(await service(), blight);

        expect(answer.status, AssistantStatus.answered, reason: why(answer));
        expect(modelCalls, isEmpty);
        expect(answer.placement!['phoneModelRefused'], isNotNull);
        expect(part(answer, 'startRefused'), contains('mobile/L'));
        expect(part(answer, 'answer')['site'], 'facts');
        expect(answer.answeredBy, ExecutionSite.local);
      });
    }

    test('but a low battery that is charging allows it', () async {
      phone
        ..battery = .05
        ..charging = true;

      final answer = await ask(await service(), rain);

      expect(answer.placement!['phoneModelRefused'], isNull);
    });
  });

  group('the answer', () {
    test('is written on the phone when the cloud fails', () async {
      server.onFinalize = (_) => jsonReply(const {}, status: 503);

      final answer = await ask(await service(), blight);

      expect(answer.status, AssistantStatus.answered, reason: why(answer));
      expect(part(answer, 'answer')['chosen'], 'cloud');
      expect(part(answer, 'answer')['site'], 'phone');
      expect(answer.answeredBy, ExecutionSite.local);
      expect(
        modelCalls,
        containsAllInOrder([SlmRole.synthesizer, SlmRole.judge]),
      );
    });

    test('is the checked facts when the phone would be worse', () async {
      server.onFinalize = (_) => jsonReply(const {}, status: 503);

      final answer = await ask(await service(), rain);

      expect(part(answer, 'answer')['site'], 'facts', reason: why(answer));
      expect(modelCalls, [SlmRole.planner]);
      expect(answer.answeredBy, ExecutionSite.local);
    });

    test('is not asked of the cloud for products found on the phone', () async {
      guide = OnePageGuide(withProduct: true);
      final s = await service(
        settings: cloudOn(location: false, photos: false),
      );
      server.onTask = (_) => jsonReply(const {}, status: 503);

      final answer = await ask(
        s,
        'What spray controls early blight on tomato?',
      );

      expect(server.finalizations, isEmpty, reason: why(answer));
      expect(part(answer, 'answer')['obstacle'], isNotNull);
      expect(part(answer, 'answer')['site'], isNot('cloud'));
      expect(answer.text, contains('32 g'));
    });

    test('runs again the task the cloud Judge sends back', () async {
      server.onFinalize = (call) => server.finalizations.length == 1
          ? revises(call, [
              (call.request['tasks']! as List).cast<Map>().first['taskId']
                  as String,
            ])
          : writes(call, written);

      final answer = await ask(await service(), rain);

      expect(answer.answeredBy, ExecutionSite.cloud, reason: why(answer));
      expect(ran(answer), ['weather.forecast@local', 'weather.forecast@local']);
      expect(weather.forecastCalls, 2);
    });

    test('whose connection was lost once is asked for again', () async {
      var drops = 2;
      server.onFinalize = (call) =>
          drops-- > 0 ? dropConnection(call) : writes(call, written);

      final answer = await ask(await service(), rain);

      expect(answer.answeredBy, ExecutionSite.cloud, reason: why(answer));
      expect(list(answer, 'lostCalls').single['sentAgain'], true);
      expect({
        for (final f in server.finalizations) f.request['requestId'],
      }, hasLength(1));
    });
  });

  group('a task whose connection was lost', () {
    test('is sent again when the link holds', () async {
      var drops = 2;
      server.onTask = (call) =>
          drops-- > 0 ? dropConnection(call) : cloudOk(call);

      final answer = await ask(await service(), hardRain);

      expect(ran(answer), ['weather.forecast@cloud'], reason: why(answer));
      expect(list(answer, 'lostCalls').single['sentAgain'], true);
      expect(server.attempts, 1);
    });

    test('goes to the phone when the link stays down', () async {
      server.onTask = (call) {
        phone.connected = false;
        return dropConnection(call);
      };
      final s = await service(attemptLimit: const Duration(seconds: 3));

      final answer = await ask(s, hardRain);

      expect(ran(answer), [
        'weather.forecast@cloud',
        'weather.forecast@local',
      ], reason: why(answer));
      expect(list(answer, 'lostCalls').single['sentAgain'], false);
      expect(server.finalizations, isEmpty);
      expect(history.value.at(1.4).drops, 1);
    });
  });

  test('a turn that starts offline is only counted', () async {
    phone.connected = false;

    final answer = await ask(await service(), rain);

    expect(answer.placement, isNull);
    expect(history.value.at(1.4).startedOffline, 1);
    expect(server.plans, isEmpty);
  });

  test('switched off, no plan is asked for and nothing is recorded', () async {
    final answer = await ask(await service(cost: false), rain);

    expect(answer.status, AssistantStatus.answered, reason: why(answer));
    expect(answer.placement, isNull);
    expect(server.plans, isEmpty);
    expect(server.attempts, 1);
    expect(history.value.at(1.4).questions, 0);
  });

  test('the record holds no words of the question', () async {
    final answer = await ask(
      await service(),
      'Should I spray my tomato in Jaffna tomorrow if it rains?',
    );

    final record = jsonEncode(answer.placement).toLowerCase();
    for (final word in ['jaffna', 'tomato', 'should i', written, '9.6']) {
      expect(record, isNot(contains(word.toLowerCase())));
    }
    expect(answer.placement!['tokens'], isNull);
    expect(answer.placement!['policyVersion'], isNotEmpty);
  });
}

/// A guide that knows no disease by name.
class _UnknownNames extends OnePageGuide {
  @override
  Future<SubjectResolution> resolve(String topic, Crop crop) async =>
      NotFound();
}

class _MemoryHistory implements LinkHistoryStore {
  LinkHistory value = LinkHistory();

  @override
  Future<LinkHistory> read() async => value;

  @override
  Future<void> write(LinkHistory history) async => value = history;
}

/// A phone whose state a test may change, also in the middle of a turn.
class _Phone implements PlacementObservationSource {
  int memory = 1024 * 1024 * 1024;
  ThermalState thermal = ThermalState.nominal;
  double? battery = .8;
  bool? charging;
  bool connected = true;
  Duration? roundTrip;
  int? upload;

  @override
  Future<PlacementObservations> read(DateTime now) =>
      FixedPlacementObservations(
        availableMemoryBytes: memory,
        thermalState: thermal,
        networkConnected: connected,
        batteryFraction: battery,
        isCharging: charging,
        roundTripTime: roundTrip,
        uploadBytesPerSecond: upload,
      ).read(now);
}
