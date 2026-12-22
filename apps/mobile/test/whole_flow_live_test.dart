import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/soil_packs.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../evaluation/slm/planner_eval/http_slm_inference.dart';
import 'support/assistant_fixtures.dart';

/// Whole questions with a real model, real weather and the real soil packs.
/// Only the photo model is a fake. Skipped unless a server is named; see
/// `evaluation/slm/planner_eval/README.md`.
///
/// Model answers vary, so this checks what must hold for any answer and prints
/// the rest: which plan was made, what each task did and what the farmer reads.
void main() {
  final server = Platform.environment['CROPTIMUM_LIVE_MODEL'];
  final packs = Platform.environment['CROPTIMUM_LIVE_PACKS'];

  test(
    'the whole flow works together',
    () async {
      final soil = await openSoilPacks(packs!);
      expect(soil.outcome, SoilPacksOutcome.opened, reason: soil.reason);
      final registrations = defaultRegistrations(
        weather: WeatherForecastWorker(
          forecastSource: OpenMeteoForecastSource(get: DartIoHttpClient().get),
        ),
        pest: PestAgent(
          FakeVision(confidentVision),
          FakeKnowledge(cutwormEvidence),
        ),
        soilKnowledge: soil.packs!.knowledge,
        soilMap: soil.packs!.map,
      );
      final dir = Directory.systemTemp.createTempSync('croptimum_live_');
      final store = await openWorkflowStore(
        path: '${dir.path}/workflow.db',
        registrations: registrations,
      );
      addTearDown(() async {
        await store.close();
        dir.deleteSync(recursive: true);
      });
      final model = _PerRole(Uri.parse(server!));
      final errors = <Object>[];
      final service = AssistantTurnService(
        registrations: registrations,
        store: store,
        inputBuilder: TurnInputBuilder(
          dates: TurnDateReader(),
          locations: TurnLocationResolver(),
          soil: soil.packs!.knowledge,
        ),
        inference: model,
        wholePlanPrompt: WholePlanPrompt(declaredOperations),
        onRunnerError: (operation, error, _) => errors.add(error),
      );

      for (final (question, photo) in _questions) {
        model.calls.clear();
        model.checked = null;
        final watch = Stopwatch()..start();
        final answer = await service.ask(
          AssistantRequest(
            question: question,
            photoReference: photo ? 'file:///photos/1.jpg' : null,
          ),
        );
        _show(question, photo, answer, model, watch.elapsed);
        final planning = model.calls.where((c) => c.role == SlmRole.planner);
        expect(planning, hasLength(1), reason: 'one planning call per turn');
        expect(
          answer.status,
          isNot(anyOf(AssistantStatus.failed, AssistantStatus.timedOut)),
          reason: '$question: ${answer.notice} ${answer.detail}',
        );
        expect(
          answer.text ?? answer.notice,
          isNotEmpty,
          reason: 'the farmer is always told something',
        );
      }
      expect(errors, isEmpty);
    },
    skip: server == null || packs == null ? 'needs a model server' : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

const _questions = [
  ('Will it rain in Kandy tomorrow?', false),
  ('How much urea for 2 acres of rainfed paddy in Kurunegala?', false),
  ('How much fertilizer for maize, and will it rain in Kandy tomorrow?', false),
  ('My soil pH is 5.0. Is that ok for tomato?', false),
  ('What soil does Anuradhapura have?', false),
  ('How do I make compost?', false),
  ('What is eating my brinjal leaves?', false),
  ('What is this insect? Will it rain in Galle tomorrow?', true),
  ('What is this insect? My soil pH is 5.0, is that ok for tomato?', true),
  ('What soil does Galle have? Will it rain there tomorrow?', false),
  ('How much fertilizer should I use?', false),
  ('What is the price of tomatoes today?', false),
];

typedef _Call = ({SlmRole role, String output, Duration elapsed});

/// One server for every role: only the Planner uses the adapter, as on the
/// phone.
class _PerRole implements SlmInference {
  _PerRole(Uri server)
    : _adapter = HttpSlmInference(endpoint: server, adapterScale: 1),
      _bare = HttpSlmInference(endpoint: server, adapterScale: 0);

  final HttpSlmInference _adapter;
  final HttpSlmInference _bare;
  final calls = <_Call>[];

  /// The checked text the last answer was rewritten from.
  String? checked;

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    if (request.role == SlmRole.synthesizer) {
      checked = (jsonDecode(request.input) as Map)['checkedFindings'] as String;
    }
    final result = await (request.role == SlmRole.planner ? _adapter : _bare)
        .infer(request);
    calls.add((
      role: request.role,
      output: switch (result) {
        SlmSuccess(:final output) => output,
        SlmFailure(:final reason) => 'FAILED ${reason.name}',
      },
      elapsed: result.metrics.elapsed,
    ));
    return result;
  }
}

/// Numbers of the checked text that the answer does not hold.
Set<String> _lost(String? checked, String? answer) {
  final number = RegExp(r'\d+(?:\.\d+)?');
  Set<String> numbers(String? text) => {
    for (final match in number.allMatches(text ?? '')) match[0]!,
  };
  return answer == null ? {} : numbers(checked).difference(numbers(answer));
}

void _show(
  String question,
  bool photo,
  AssistantAnswer answer,
  _PerRole model,
  Duration elapsed,
) {
  // ignore: avoid_print
  print(
    [
      '\n### $question${photo ? ' [photo]' : ''}',
      for (final call in model.calls)
        '${call.role.name} ${call.elapsed.inMilliseconds} ms: '
            '${jsonEncode(call.output)}',
      'tasks: ${{for (final t in answer.tasks) t.operation: t.state.name}}',
      'status: ${answer.status.name}, plan from ${answer.planSource?.name}, '
          'missing ${answer.missingSlot}, ${elapsed.inMilliseconds} ms',
      'checked: ${model.checked}',
      'answer: ${answer.text}',
      'numbers lost in the answer: ${_lost(model.checked, answer.text)}',
      'notice: ${answer.notice}${answer.detail == null ? '' : ' (${answer.detail})'}',
    ].join('\n'),
  );
}
