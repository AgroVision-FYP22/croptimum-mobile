import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/answer_sites.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/cloud_access.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:croptimum_mobile/app/placement_observations.dart';
import 'package:croptimum_mobile/app/trained_prompts.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../evaluation/slm/planner_eval/http_slm_inference.dart';
import 'support/assistant_fixtures.dart';
import 'support/cloud_fixtures.dart';

/// Whole questions on a computer, with the agents, files, model and adapters
/// the app uses in answering mode (ADR 0020). Nothing is a fake but the phone's
/// position, which is the middle of Kandy. Skipped unless a model server is
/// named; `evaluation/slm/planner_eval/README.md` says how to run it.
///
/// It checks that every turn ends properly and prints the rest. A pass does not
/// mean the answers are right: read them.
void main() {
  final environment = Platform.environment;
  final server = environment['CROPTIMUM_LIVE_MODEL'];

  test(
    'the full pipeline answers',
    () async {
      final photos = environment['CROPTIMUM_LIVE_PHOTOS'];
      final cloud = await _cloud(environment);
      final model = _Roles(Uri.parse(server!));
      final errors = <Object>[];
      final service = await _service(environment, model, cloud, errors);

      final bad = <String>[];
      for (final (question, photo) in _questions) {
        if (photo != null && photos == null) continue;
        model.calls.clear();
        final watch = Stopwatch()..start();
        final answer = await service.ask(
          AssistantRequest(
            question: question,
            photoReference: photo == null ? null : '$photos/$photo',
          ),
        );
        _show(question, photo, answer, model.calls, watch.elapsed);
        final broken = {
          AssistantStatus.failed,
          AssistantStatus.timedOut,
        }.contains(answer.status);
        if (broken || (answer.text ?? answer.notice ?? '').isEmpty) {
          bad.add('$question: ${answer.status.name} ${answer.detail}');
        }
      }
      expect(bad, isEmpty);
      expect(errors, isEmpty);
    },
    skip: server == null ? 'needs a model server' : false,
    timeout: const Timeout(Duration(minutes: 9)),
  );

  // The four pairs of a Synthesizer and a Judge (ADR 0024), side by side. It
  // prints each draft and verdict. The verdicts are not checked: they are what
  // is being measured.
  test(
    'each site judges each site',
    () async {
      final cloud = await _cloud(environment);
      final errors = <Object>[];
      final unavailable = <String>[];
      Future<void> run(AnswerSites sites) async {
        final name =
            '${siteName(sites.writer)} writes, ${siteName(sites.judge)} judges';
        final service = await _service(
          environment,
          _Roles(Uri.parse(server!)),
          cloud,
          errors,
        );
        for (final question in _siteQuestions) {
          final answer = await service.ask(
            AssistantRequest(question: question, sites: sites),
          );
          final trial = answer.siteTest;
          // ignore: avoid_print
          print(
            'SITES ${jsonEncode({
              'pair': name,
              'question': question,
              'status': answer.status.name,
              'end': trial?.end.name,
              'problem': trial?.problem,
              'rule': trial?.restricted ?? false ? 'pesticide' : trial?.fault?.name,
              'verdict': trial?.verdict?.name,
              'reason': trial?.judgeReason,
              'draft': trial?.draft,
              'shown': answer.parts?.direct,
              'facts': answer.parts?.lines.length,
              'tasks': [for (final t in answer.tasks) '${t.operation} ${t.site?.name}'],
            })}',
          );
          if (trial?.problem case final problem?) {
            unavailable.add('$name, $question: $problem');
          }
        }
      }

      await Future.wait([
        for (final writer in ExecutionSite.values)
          for (final judge in ExecutionSite.values)
            run((writer: writer, judge: judge)),
      ]);
      expect(errors, isEmpty);
      expect(unavailable, isEmpty);
    },
    skip: server == null || environment['CROPTIMUM_LIVE_SITES'] != 'true'
        ? 'needs a model server, a backend and CROPTIMUM_LIVE_SITES=true'
        : false,
    timeout: const Timeout(Duration(minutes: 9)),
  );
}

/// The turn service the app builds, over real files and a store of its own.
Future<AssistantTurnService> _service(
  Map<String, String> environment,
  SlmInference model,
  CloudAccess? cloud,
  List<Object> errors,
) async {
  final disease = await openDiseaseFiles(
    environment['CROPTIMUM_LIVE_PACKS']!,
    readPhoto: (reference) => File(reference).readAsBytes(),
  );
  expect(disease.problems, isEmpty);
  expect(disease.services?.photoCheck, isNotNull);
  final registrations = appRegistrations(disease: disease.services);
  final directory = Directory.systemTemp.createTempSync('croptimum_live_');
  final store = await openWorkflowStore(
    path: '${directory.path}/workflow.db',
    registrations: registrations,
  );
  addTearDown(() async {
    await store.close();
    directory.deleteSync(recursive: true);
  });
  return AssistantTurnService(
    registrations: registrations,
    store: store,
    inputBuilder: TurnInputBuilder(
      dates: TurnDateReader(),
      locations: TurnLocationResolver(phone: FakePhone(kandy)),
      cropNames: diseaseCropNames,
    ),
    inference: model,
    cloud: cloud,
    observations: FixedPlacementObservations(networkConnected: cloud != null),
    wholePlanPrompt: WholePlanPrompt(
      appOperations,
      style: environment['CROPTIMUM_LIVE_PLANNER_PROMPT'] == 'short'
          ? WholePlanPromptStyle.short
          : WholePlanPromptStyle.long,
    ),
    answersQuestion: true,
    answeringPrompts: trainedAnsweringPrompts(SlmRole.values.toSet()),
    namesDisease: (question, crop) =>
        namesDisease(disease.services!.knowledge, question, crop: crop),
    onRunnerError: (_, error, _) => errors.add(error),
    choosesSites: true,
  );
}

const _questions = <(String, String?)>[
  ('Will it rain tomorrow?', null),
  ('Will it rain in Galle tomorrow?', null),
  ('Will it rain next month?', null),
  ('Can I spray my tomatoes tomorrow?', null),
  ('How do I treat late blight on my tomato?', null),
  ('What causes early blight in potato?', null),
  ('How can I prevent anthracnose in my capsicum?', null),
  ('Will it rain tomorrow, and how do I treat late blight on my tomato?', null),
  ('Rain is coming tomorrow. What should I do about potato late blight?', null),
  ('What is this disease on my potato?', 'pot_late_blight_01.jpg'),
  ('What is this disease on my tomato?', 'tom_early_blight_08.jpg'),
  (
    'What is wrong with my potato, and will it rain tomorrow?',
    'pot_early_blight_08.jpg',
  ),
  ('What is the price of tomatoes today?', null),
];

const _siteQuestions = [
  'Will it rain tomorrow?',
  'Can I spray my tomatoes tomorrow?',
  'What causes early blight in potato?',
  'How do I treat late blight on my tomato?',
  'How can I prevent anthracnose in my capsicum?',
];

/// Signed in to the backend that is named, or null: then the phone does all.
Future<CloudAccess?> _cloud(Map<String, String> environment) async {
  final address = environment['CROPTIMUM_LIVE_BACKEND'];
  if (address == null) return null;
  final cloud = createCloudAccess(
    address,
    store: MemoryTokens(),
    settings: MemorySettings(cloudOn(photos: false)),
  )!;
  await cloud.session.signIn(
    email: environment['CROPTIMUM_LIVE_EMAIL']!,
    password: environment['CROPTIMUM_LIVE_PASSWORD']!,
  );
  await cloud.session.loadProfile();
  addTearDown(cloud.session.signOut);
  return cloud;
}

typedef _Call = ({SlmRole role, SlmRequest request, SlmResult result});

/// One server with the three adapters, given in the order of [SlmRole.values].
class _Roles implements SlmInference {
  _Roles(Uri server)
    : _roles = {
        for (final role in SlmRole.values)
          role: HttpSlmInference(
            endpoint: server,
            adapterScale: 1,
            adapterId: role.index,
          ),
      };

  final Map<SlmRole, HttpSlmInference> _roles;
  final calls = <_Call>[];

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    final result = await _roles[request.role]!.infer(request);
    calls.add((role: request.role, request: request, result: result));
    return result;
  }
}

void _show(
  String question,
  String? photo,
  AssistantAnswer answer,
  List<_Call> calls,
  Duration elapsed,
) {
  // ignore: avoid_print
  print(
    [
      '\n### $question${photo == null ? '' : ' [$photo]'}',
      for (final call in calls)
        '${call.role.name} ${call.result.metrics.elapsed.inMilliseconds} ms: '
            '${jsonEncode(switch (call.result) {
              SlmSuccess(:final output) => output,
              SlmFailure(:final reason) => 'FAILED ${reason.name}',
            })}',
      for (final task in answer.tasks)
        'task ${task.operation} ${task.state.name} on ${task.site?.name}: '
            '${task.summary}',
      'status ${answer.status.name}, plan from ${answer.planSource?.name}, '
          'missing ${answer.missingSlot}, written by '
          '${answer.answeredBy?.name}, ${elapsed.inMilliseconds} ms',
      'ANSWER: ${answer.text}',
      'NOTICE: ${answer.notice} ${answer.detail ?? ''}',
    ].join('\n'),
  );
}
