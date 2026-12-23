import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/fallback_plan.dart';
import 'package:croptimum_mobile/app/soil_packs.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../evaluation/slm/planner_eval/http_slm_inference.dart';
import 'support/assistant_fixtures.dart';

/// Runs the Planner evaluation set through the app's own planning code and
/// writes one JSON line per question. Scoring is done outside the app. Skipped
/// unless a server is named; see `evaluation/slm/planner_eval/README.md`.
///
/// Each question is planned three ways:
/// - `labelled`: the model and the Plan Validator with the labelled inputs;
/// - `app`: a whole turn of the assistant, which reads the inputs itself;
/// - `keywords`: the keyword plan the app falls back to.
///
/// The agents behind the plan are fakes, and only the Planner uses the model.
void main() {
  final env = Platform.environment;
  final server = env['CROPTIMUM_LIVE_MODEL'];
  final packs = env['CROPTIMUM_LIVE_PACKS'];
  final dataset = env['CROPTIMUM_PLANNER_EVAL'];
  final out = env['CROPTIMUM_PLANNER_EVAL_OUT'];
  final ready = ![server, packs, dataset, out].contains(null);

  test(
    'the evaluation questions go through the app planning code',
    () async {
      final cases = [
        for (final line in File(dataset!).readAsLinesSync())
          if (line.trim().isNotEmpty) jsonDecode(line) as Map<String, Object?>,
      ];
      final sealed = cases.where((item) => item['split'] != 'dev');
      final mode = env['CROPTIMUM_PLANNER_EVAL_FINAL'];
      if (mode == 'unreviewed') {
        // A preliminary result, which must be reported as one.
      } else if (mode == 'yes') {
        expect(
          sealed.where((item) => (item['review'] as Map)['final'] == null),
          isEmpty,
          reason: 'the labels of the test questions are not reviewed yet',
        );
      } else {
        expect(sealed, isEmpty, reason: 'the test questions are sealed');
      }
      expect(File(out!).existsSync(), isFalse, reason: 'never overwritten');

      final soil = await openSoilPacks(packs!);
      expect(soil.outcome, SoilPacksOutcome.opened, reason: soil.reason);
      final registrations = defaultRegistrations(
        weather: WeatherForecastWorker(
          forecastSource: OpenMeteoForecastSource(get: FakeWeatherHttp().get),
        ),
        pest: PestAgent(
          FakeVision(confidentVision),
          FakeKnowledge(cutwormEvidence),
        ),
        soilKnowledge: soil.packs!.knowledge,
        soilMap: soil.packs!.map,
      );
      final dir = Directory.systemTemp.createTempSync('croptimum_eval_');
      final store = await openWorkflowStore(
        path: '${dir.path}/workflow.db',
        registrations: registrations,
      );
      addTearDown(() async {
        await store.close();
        dir.deleteSync(recursive: true);
      });
      final model = _PlannerOnly(Uri.parse(server!));
      final prompt = WholePlanPrompt(declaredOperations);
      final rows = <String>[];

      for (final item in cases) {
        final question = item['message'] as String;
        final known = (item['already_known'] as List).cast<String>();
        final plans = item['plans'] as Map<String, Object?>;
        final labels = plans['app'] as Map<String, Object?>;
        final builder = TurnInputBuilder(
          dates: TurnDateReader(),
          locations: TurnLocationResolver(
            phone: FakePhone(known.contains('place') ? kandy : null),
          ),
          soil: soil.packs!.knowledge,
        );
        final photo = known.contains('photo') ? 'file:///photos/1.jpg' : null;

        Map<String, Object?>? labelled;
        if (labels['inputs'] case final List<Object?> inputs) {
          labelled = await _withLabels(
            question,
            _slots(inputs.cast<Map<String, Object?>>()),
            labels['user'] as String,
            registrations,
            prompt,
            model,
          );
        }

        final read = await builder.build(
          question: question,
          photoReference: photo,
        );
        model.replies.clear();
        final answer = await AssistantTurnService(
          registrations: registrations,
          store: store,
          inputBuilder: builder,
          inference: model,
          wholePlanPrompt: prompt,
        ).ask(AssistantRequest(question: question, photoReference: photo));
        final replies = [...model.replies];

        // The same reply again, for what the assistant does not report.
        final replay = await _propose(
          question,
          read.planningInputs,
          registrations,
          prompt,
          _Fixed(replies.single),
        );
        final catalog = catalogForTurn(registrations, _turn);
        // After the model declines, the assistant may still look at a photo.
        final photoOnly =
            replay['plannerError'] == 'unsupportedRequest' &&
                answer.tasks.isNotEmpty
            ? fallbackProposal(
                registrations: registrations,
                catalog: catalog,
                question: question,
                locale: 'en-LK',
                inputs: read,
                useKeywords: false,
              )
            : null;
        final keywords = fallbackProposal(
          registrations: registrations,
          catalog: catalog,
          question: question,
          locale: 'en-LK',
          inputs: read,
        );
        rows.add(
          jsonEncode({
            'id': item['id'],
            'labelled': labelled,
            'app': {
              ...replay,
              'photoPlan': photoOnly == null
                  ? null
                  : _validated(
                      photoOnly,
                      catalog,
                      read.planningInputs,
                      registrations,
                    )['plan'],
              'inputs': [
                for (final slot in read.planningInputs)
                  if (slot.present)
                    {
                      'name': slot.name,
                      'type': slot.type.value,
                      'value': slot.sourceText,
                    },
              ],
              'planningCalls': replies.length,
              'source': answer.planSource?.name,
              'status': answer.status.name,
              'missingSlot': answer.missingSlot,
              'ran': [for (final task in answer.tasks) task.operation],
              'notice': answer.notice,
            },
            'keywords': keywords == null
                ? {'plan': 'none'}
                : _validated(
                    keywords,
                    catalog,
                    read.planningInputs,
                    registrations,
                  ),
          }),
        );
      }
      File(out).writeAsStringSync('${rows.join('\n')}\n');
    },
    skip: ready ? false : 'needs a model server and the evaluation set',
    timeout: const Timeout(Duration(minutes: 20)),
  );
}

final _turn = ResolvedTurn(
  turnId: 'eval',
  revision: 1,
  mode: ExecutionMode.mobile,
  coordinator: TurnCoordinator.mobile,
  allowedSites: const {ExecutionSite.local},
  permissions: const ExecutionPermissions(),
  policyVersion: turnPolicyVersion,
);

/// Every slot of the app, filled where the labels fill it.
List<PlanningInput> _slots(List<Map<String, Object?>> labels) {
  final byName = {for (final label in labels) label['name']: label};
  return [
    for (final slot in TurnInputs.slotTypes.entries)
      PlanningInput(
        name: slot.key,
        type: slot.value,
        present: byName.containsKey(slot.key),
        sourceText: byName[slot.key]?['value'] as String?,
      ),
  ];
}

Future<Map<String, Object?>> _withLabels(
  String question,
  List<PlanningInput> slots,
  String expectedInput,
  List<AgentRegistration> registrations,
  WholePlanPrompt prompt,
  SlmInference model,
) async => {
  // Whether the app writes the prompt the data set was built with.
  'samePrompt': prompt.input(slots, question) == expectedInput,
  ...await _propose(question, slots, registrations, prompt, model),
};

/// The Planner and the Plan Validator, as `AssistantTurnService` calls them.
Future<Map<String, Object?>> _propose(
  String question,
  List<PlanningInput> slots,
  List<AgentRegistration> registrations,
  WholePlanPrompt prompt,
  SlmInference model,
) async {
  final catalog = catalogForTurn(registrations, _turn);
  final recorder = _Recorder(model);
  var leftOut = const <String>[];
  SlmMetrics? metrics;
  Map<String, Object?> result;
  try {
    final proposal =
        await WholePlanSlmPlanner(
          inference: recorder,
          prompt: prompt,
          onUnserved: (specs) =>
              leftOut = [for (final spec in specs) spec.id.value],
          onMetrics: (value) => metrics = value,
        ).propose(
          PlanningRequest(
            turn: _turn,
            question: question.trim(),
            catalog: catalog,
            inputs: slots,
            locale: 'en-LK',
            deadline: DateTime.now().add(const Duration(seconds: 60)),
            cancellation: Completer<void>().future,
          ),
        );
    result = _validated(proposal, catalog, slots, registrations);
  } on PlannerException catch (error) {
    result = {'plan': 'none', 'plannerError': error.code.name};
  }
  return {
    'reply': recorder.reply,
    ...result,
    'leftOut': leftOut,
    'elapsedMs': metrics?.elapsed.inMilliseconds,
  };
}

Map<String, Object?> _validated(
  PlannerProposal proposal,
  OperationCatalog catalog,
  List<PlanningInput> slots,
  List<AgentRegistration> registrations,
) {
  final result = PlanValidator().validate(
    ValidatePlanRequest(
      proposal: proposal,
      turn: _turn,
      catalog: catalog,
      inputs: slots,
    ),
  );
  final empty = {
    for (final slot in slots)
      if (!slot.present) slot.name,
  };
  final specs = {for (final spec in catalog.operations) spec.id: spec};
  return {
    // In the notation of the data set. Tasks have no references here, because
    // no operation of the app takes another's result.
    'plan': [
      for (final task in proposal.tasks)
        '${task.operationId.value}(${[for (final port in specs[task.operationId]!.inputs) switch (task.inputs[port.name]) {
            InputBinding(sourceKind: InputSourceKind.turnInput, :final sourceId) => empty.contains(sourceId) ? '?' : sourceId,
            InputBinding(sourceKind: InputSourceKind.taskOutput, :final sourceId) => '@$sourceId',
            _ => '-',
          }].join(', ')})',
    ].join('; '),
    'validation': result.status.name,
    'missing': result.missingInputs,
    'issues': [for (final issue in result.issues) issue.code.name],
  };
}

/// Sends only planning to the server. The Synthesizer's draft is empty, so the
/// assistant shows the checked text; that does not change the plan.
class _PlannerOnly implements SlmInference {
  _PlannerOnly(Uri server) : _server = HttpSlmInference(endpoint: server);

  final HttpSlmInference _server;
  final replies = <SlmResult>[];

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    if (request.role != SlmRole.planner) {
      return const SlmSuccess(
        '',
        SlmMetrics(elapsed: Duration.zero, queue: Duration.zero),
      );
    }
    final result = await _server.infer(request);
    replies.add(result);
    return result;
  }
}

class _Fixed implements SlmInference {
  const _Fixed(this.result);

  final SlmResult result;

  @override
  Future<SlmResult> infer(SlmRequest request) async => result;
}

class _Recorder implements SlmInference {
  _Recorder(this.inner);

  final SlmInference inner;
  String? reply;

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    final result = await inner.infer(request);
    reply = switch (result) {
      SlmSuccess(:final output) => output,
      SlmFailure(:final reason) => 'FAILED ${reason.name}',
    };
    return result;
  }
}
