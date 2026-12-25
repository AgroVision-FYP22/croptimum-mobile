import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/answer_sites.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/cloud_access.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:croptimum_mobile/app/placement_observations.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';
import 'support/cloud_fixtures.dart';

const _phone = ExecutionSite.local;
const _cloud = ExecutionSite.cloud;

const _phoneText = 'Yes, rain is likely, so take an umbrella.';
const _cloudText = 'Rain is expected tomorrow, so keep a raincoat with you.';
const _cited = 'Rain is expected tomorrow [F1], so keep a raincoat with you.';

/// Whole questions with the Synthesizer and the Judge on chosen sites. The
/// cloud, the network and the model are fakes.
void main() {
  late Directory dir;
  late DurableWorkflowStateStore store;
  late FakeCloud server;

  /// The model calls after planning.
  late List<SlmRequest> calls;
  late String phoneDraft;
  late String phoneVerdict;
  late bool cloudPasses;
  late OnePageGuide guide;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_sites_');
    calls = [];
    phoneDraft = _phoneText;
    phoneVerdict = 'PASS';
    cloudPasses = true;
    guide = OnePageGuide();
    server = FakeCloud()
      ..onFinalize = (call) => switch (call.request['stage']) {
        'write' => drafts(call, _cloudText, cited: _cited),
        'judge' => rules(
          call,
          pass: cloudPasses,
          // The server removes its fact markers.
          text: call.request['draft'] == _cited ? _cloudText : null,
        ),
        _ => writes(call, 'Written and judged in the cloud.'),
      };
  });

  tearDown(() async {
    await store.close();
    dir.deleteSync(recursive: true);
  });

  Future<AssistantTurnService> service({
    UserExecutionSettings? settings,
    bool signedIn = true,
    bool adapters = true,
    bool choosesSites = true,
  }) async {
    final registrations = appRegistrations(
      disease: DiseaseServices(
        knowledge: guide,
        diagnostics: const NoDiagnostics(),
      ),
      httpGet: FakeWeatherHttp().get,
    );
    store = await openWorkflowStore(
      path: '${dir.path}/workflow.db',
      registrations: registrations,
    );
    final session = createAccountSession(
      cloudAddress,
      store: MemoryTokens(signedIn ? 'fake-stored' : null),
      transport: server.send,
    )!;
    await session.restore();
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
      ),
      observations: const FixedPlacementObservations(networkConnected: true),
      inference: scriptedModel((request) {
        if (request.role == SlmRole.planner) return 'not a plan';
        calls.add(request);
        return request.role == SlmRole.judge ? phoneVerdict : phoneDraft;
      }),
      answersQuestion: adapters,
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 20),
      choosesSites: choosesSites,
    );
  }

  Future<AssistantAnswer> ask(
    AssistantTurnService service,
    ExecutionSite? writer,
    ExecutionSite? judge, {
    String question = 'Will it rain tomorrow?',
  }) async {
    final answer = await service.ask(
      AssistantRequest(
        question: question,
        sites: writer == null ? null : (writer: writer, judge: judge!),
      ),
    );
    expect(answer.status, AssistantStatus.answered, reason: answer.notice);
    return answer;
  }

  List<Object?> stages() => [
    for (final call in server.finalizations) call.request['stage'],
  ];

  /// The answer the farmer reads is the checked facts and nothing else.
  void expectFactsAlone(AssistantAnswer answer) {
    expect(answer.parts?.lines, isNotEmpty);
    expect(answer.parts!.direct, isNull);
  }

  for (final (writer, judge) in const [
    (_phone, _phone),
    (_phone, _cloud),
    (_cloud, _phone),
    (_cloud, _cloud),
  ]) {
    group('${siteName(writer)} writes and ${siteName(judge)} judges:', () {
      final text = writer == _phone ? _phoneText : _cloudText;

      void expectOnlyTheChosen() {
        expect(calls.map((call) => call.role), [
          if (writer == _phone) SlmRole.synthesizer,
          if (judge == _phone) SlmRole.judge,
        ]);
        expect(stages(), [
          if (writer == _cloud) 'write',
          if (judge == _cloud) 'judge',
        ]);
      }

      test('a passed answer is shown above the facts', () async {
        final answer = await ask(await service(), writer, judge);

        expectOnlyTheChosen();
        expect(answer.parts!.direct, text);
        expect(answer.text, contains('rain 12.3 mm'));
        expect(answer.answeredBy, writer);
        final test = answer.siteTest!;
        expect(test.end, AnswerTestEnd.passed);
        expect(test.sites, (writer: writer, judge: judge));
        expect(test.draft, text);
        expect(test.verdict, JudgeDecision.pass);
        // The Judge saw the text that is shown.
        if (judge == _phone) {
          expect(calls.last.input, contains(text));
        } else {
          expect(
            server.finalizations.last.request['draft'],
            writer == _cloud ? _cited : text,
          );
        }
      });

      test('a refused draft is recorded but not shown', () async {
        cloudPasses = false;
        phoneVerdict = 'ABSTAIN';
        final answer = await ask(await service(), writer, judge);

        expectOnlyTheChosen();
        expectFactsAlone(answer);
        expect(answer.text, isNot(contains(text)));
        expect(answer.answeredBy, _phone);
        final test = answer.siteTest!;
        expect(test.end, AnswerTestEnd.refusedByJudge);
        expect(test.draft, text);
        expect(test.verdict, JudgeDecision.abstain);
        expect(test.judgeReason, isNotEmpty);
      });
    });
  }

  group('no other site takes over when', () {
    Future<void> check(
      AssistantTurnService service,
      ExecutionSite writer,
      ExecutionSite judge,
      String why, {
      String question = 'Will it rain tomorrow?',
    }) async {
      final answer = await ask(service, writer, judge, question: question);

      expectFactsAlone(answer);
      final test = answer.siteTest!;
      expect(test.end, AnswerTestEnd.unavailable);
      expect(test.problem, contains(why));
      expect(test.verdict, isNull);
      if (writer == _cloud) expect(calls, isEmpty);
      if (judge == _cloud) {
        expect(calls.map((c) => c.role), isNot(contains(SlmRole.judge)));
      }
    }

    test('the cloud Synthesizer fails', () async {
      server.onFinalize = (_) => jsonReply(const {}, status: 503);
      await check(await service(), _cloud, _phone, 'Synthesizer (Cloud)');
    });

    test('the cloud Judge fails', () async {
      server.onFinalize = (call) => cannotWrite(call, 'unavailable');
      await check(await service(), _phone, _cloud, 'Judge (Cloud)');
    });

    test('the server does not allow separate stages', () async {
      server.onFinalize = (call) => cannotWrite(call, 'unsupported', 'stage');
      await check(await service(), _phone, _cloud, 'not set to write and');
    });

    test('the cloud is switched off', () async {
      final s = await service(settings: UserExecutionSettings());
      await check(s, _phone, _cloud, 'the cloud is off');
      expect(server.finalizations, isEmpty);
    });

    test('nobody is signed in', () async {
      await check(await service(signedIn: false), _cloud, _phone, 'signed in');
      expect(server.finalizations, isEmpty);
    });

    test('the results used a location that is not shared', () async {
      final s = await service(settings: cloudOn(location: false));
      await check(s, _phone, _cloud, 'not shared');
      expect(server.finalizations, isEmpty);
    });

    test('the phone result holds products the server refuses', () async {
      guide = OnePageGuide(withProduct: true);
      server.onTask = (call) => cannotWrite(call, 'unavailable');
      final s = await service();
      // The failed task alone would also stop the cloud; either way it is said.
      await check(
        s,
        _phone,
        _cloud,
        'Judge (Cloud) was unavailable',
        question: 'How do I control early blight on my tomato?',
      );
      expect(server.finalizations, isEmpty);
    });

    test('the adapters are not installed', () async {
      await check(await service(adapters: false), _cloud, _phone, 'adapters');
      expect(stages(), ['write']);
    });

    test('the phone Judge gives no verdict', () async {
      phoneVerdict = 'MAYBE';
      await check(await service(), _phone, _phone, 'not a verdict');
    });
  });

  test('a fixed rule refuses a draft that the Judge passes', () async {
    phoneDraft = 'Use 20 g for each tank.';
    final answer = await ask(await service(), _phone, _cloud);

    expectFactsAlone(answer);
    final test = answer.siteTest!;
    expect(test.end, AnswerTestEnd.refusedByRules);
    expect(test.fault, AnswerFault.newNumber);
    expect(test.verdict, JudgeDecision.pass, reason: 'the Judge is measured');
  });

  test('a long cloud answer meets the phone rules only with the phone '
      'Judge', () async {
    const long = 'Rain is expected.\n\n- Keep the field drained.';
    server.onFinalize = (call) => call.request['stage'] == 'write'
        ? drafts(call, long)
        : rules(call, pass: true);
    final s = await service();

    final onPhone = await ask(s, _cloud, _phone);
    expect(onPhone.siteTest!.fault, AnswerFault.tooLong);
    expectFactsAlone(onPhone);

    final inCloud = await ask(s, _cloud, _cloud);
    expect(inCloud.siteTest!.end, AnswerTestEnd.passed);
    expect(inCloud.parts!.direct, long);
  });

  test('a restricted pesticide is refused whoever passes it', () async {
    server.onFinalize = (call) => call.request['stage'] == 'write'
        ? drafts(call, 'Spray paraquat.')
        : rules(call, pass: true);
    final answer = await ask(await service(), _cloud, _cloud);

    expectFactsAlone(answer);
    expect(answer.siteTest!.end, AnswerTestEnd.refusedByRules);
    expect(answer.siteTest!.restricted, isTrue);
  });

  test('approval of another text is no approval', () async {
    server.onFinalize = (call) => rules(call, pass: true, text: 'Other words.');
    final answer = await ask(await service(), _phone, _cloud);

    expectFactsAlone(answer);
    expect(answer.siteTest!.problem, contains('another text'));
  });

  test('the Judge is not asked when the facts hold no answer', () async {
    phoneDraft = AnsweringPrompts.notInFacts;
    final answer = await ask(await service(), _phone, _cloud);

    expectFactsAlone(answer);
    expect(answer.siteTest!.end, AnswerTestEnd.notInFacts);
    expect(server.finalizations, isEmpty);
  });

  group('the app decides as before', () {
    void expectUsual(AssistantAnswer answer) {
      expect(answer.text, 'Written and judged in the cloud.');
      expect(answer.answeredBy, _cloud);
      expect(answer.siteTest, isNull);
      expect(stages(), [null]);
      expect(calls, isEmpty);
    }

    test('without a choice', () async {
      expectUsual(await ask(await service(), null, null));
    });

    test('with a choice in a build that does not allow one', () async {
      final s = await service(choosesSites: false);
      expectUsual(await ask(s, _phone, _phone));
    });

    test('and no build allows one unless it says so', () {
      expect(answerSitesSwitch, isFalse);
    });
  });
}
