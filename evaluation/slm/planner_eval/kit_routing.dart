// Which agents a question reaches, scored on the English questions of the
// separate croptimum-eval-kit dataset. See README.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:crypto/crypto.dart';

import 'http_slm_inference.dart';

typedef _Case = ({String id, String question, Set<String> agents, String kind});

/// The kit's agent names, for the agents this app has. A question for any
/// other agent, or for none, is correctly answered by planning nothing.
const _agents = {
  'weather_agent': 'weather',
  'pest_agent': 'pest',
  'soil_agent': 'soil',
};

final _catalog = [
  weatherForecastSpec,
  pestIdentifySpec,
  pestLookupSpec,
  soilFertilizerSpec,
  soilProfileSpec,
  soilTestSpec,
  soilGuidanceSpec,
];

final _trainedPrompt = TrainedPlannerPrompt(
  trainedPlannerChoices(declaredOperations),
);

final _wholePlanPrompt = WholePlanPrompt(declaredOperations);

/// Everything but a photo: the dataset has no photos.
const _slots = {
  'question': questionValueType,
  'location': locationValueType,
  'date': dateValueType,
  'crop': cropValueType,
  'photo': photoValueType,
};

Future<void> main(List<String> arguments) async {
  if (arguments.length < 3 ||
      !const {'tune', 'check'}.contains(arguments[1]) ||
      !const {
        'topic',
        'trained',
        'plan',
        'graph',
        'keywords',
      }.contains(arguments[2])) {
    stderr.writeln(
      'dart run evaluation/slm/planner_eval/kit_routing.dart '
      'KIT_JSONL tune|check topic|trained|plan|graph|keywords [ENDPOINT]',
    );
    exitCode = 2;
    return;
  }
  final cases = _load(File(arguments[0]), arguments[1]);
  final inference = HttpSlmInference(
    endpoint: Uri.parse(
      arguments.elementAtOrNull(3) ?? 'http://127.0.0.1:8080',
    ),
  );
  final right = <String, int>{};
  final total = <String, int>{};
  for (final item in cases) {
    final operations = await _operations(arguments[2], item, inference);
    final agents = {for (final id in operations) id.split('.').first};
    final correct =
        agents.length == item.agents.length && agents.containsAll(item.agents);
    for (final key in ['all', item.kind]) {
      total.update(key, (n) => n + 1, ifAbsent: () => 1);
      right.update(
        key,
        (n) => n + (correct ? 1 : 0),
        ifAbsent: () => correct ? 1 : 0,
      );
    }
    if (!correct || item.agents.contains('soil')) {
      stdout.writeln(
        '${correct ? 'ok  ' : 'MISS'} ${item.id} expected ${item.agents} '
        'got $operations model ${jsonEncode(inference.lastOutput)}',
      );
    }
  }
  stdout.writeln({
    for (final key in total.keys) key: '${right[key]}/${total[key]}',
  });
}

/// English originals only: a variant repeats its base question. Alternate
/// questions of each expected route go to each half, in hashed order.
List<_Case> _load(File file, String half) {
  final byRoute = <String, List<_Case>>{};
  for (final line in file.readAsLinesSync()) {
    final item = jsonDecode(line) as Map<String, Object?>;
    final question = item['question'] as Map<String, Object?>;
    if (question['script'] != 'english' || item['base_id'] != null) continue;
    final expected = item['expected'] as Map<String, Object?>;
    final route =
        (expected['route'] as List?)?.cast<String>() ??
        [(item['unit'] as Map)['agent'] as String];
    final agents = {for (final name in route) ?_agents[name]};
    final key = ([...route]..sort()).join('+');
    byRoute.putIfAbsent(key, () => []).add((
      id: item['id'] as String,
      question: question['text'] as String,
      agents: agents,
      kind: agents.isNotEmpty
          ? agents.join('+')
          : route.contains('disease_agent')
          ? 'disease (no agent)'
          : 'no agent',
    ));
  }
  String order(_Case item) => '${sha256.convert(utf8.encode('s1${item.id}'))}';
  final halves = {'tune': <_Case>[], 'check': <_Case>[]};
  var index = 0;
  for (final key in byRoute.keys.toList()..sort()) {
    for (final item
        in byRoute[key]!..sort((a, b) => order(a).compareTo(order(b)))) {
      halves[index++ % 2 == 0 ? 'tune' : 'check']!.add(item);
    }
  }
  return halves[half]!;
}

Future<List<String>> _operations(
  String planner,
  _Case item,
  HttpSlmInference inference,
) async {
  if (planner == 'keywords') {
    return [
      for (final (id, roster) in [
        ('weather.any', weatherRoster),
        ('pest.any', pestRoster),
        ('soil.any', soilRoster),
      ])
        if (roster['en']!.keywords.any(item.question.toLowerCase().contains))
          id,
    ];
  }
  final turn = ResolvedTurn(
    turnId: 'eval-${item.id}',
    revision: 1,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'eval-1',
  );
  final request = PlanningRequest(
    turn: turn,
    question: item.question.trim(),
    catalog: OperationCatalog(
      turnId: turn.turnId,
      revision: turn.revision,
      mode: turn.mode,
      policyVersion: turn.policyVersion,
      version: 1,
      operations: _catalog,
    ),
    inputs: [
      for (final slot in _slots.entries)
        PlanningInput(
          name: slot.key,
          type: slot.value,
          present: slot.key != 'photo',
        ),
    ],
    locale: 'en-LK',
    deadline: DateTime.now().add(const Duration(minutes: 5)),
    cancellation: Completer<void>().future,
  );
  // Chosen by the model but left out of the plan. They still count for the
  // worker, which is what is scored.
  final leftOut = <String>[];
  try {
    final proposal = await switch (planner) {
      'graph' => LocalSlmPlanner(inference: inference),
      'trained' => TrainedOperationSlmPlanner(
        inference: inference,
        prompt: _trainedPrompt,
        onUnserved: (choices) => leftOut.addAll([
          for (final choice in choices)
            for (final operation in choice.operations)
              '${operation.id.value} (not planned)',
        ]),
      ),
      'plan' => WholePlanSlmPlanner(
        inference: inference,
        prompt: _wholePlanPrompt,
        onUnserved: (operations) => leftOut.addAll([
          for (final spec in operations) '${spec.id.value} (not planned)',
        ]),
      ),
      _ => TopicSlmPlanner(inference: inference, topics: plannerTopics),
    }.propose(request);
    // The older planner asks for a photo instead of naming the operation.
    if (proposal.clarificationSlot == 'photo') return ['pest.identify'];
    return [
      for (final task in proposal.tasks) task.operationId.value,
      ...leftOut,
    ];
  } on PlannerException catch (error) {
    if (error.code == PlannerFailureCode.unsupportedRequest) return leftOut;
    return ['failed.${error.code.name}'];
  }
}
