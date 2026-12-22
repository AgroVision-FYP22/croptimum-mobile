// Planner evaluation against a llama.cpp server. See README.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart' show plannerTopics;
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:crypto/crypto.dart';

import 'eval_config.dart';
import 'http_slm_inference.dart';
import 'scoring.dart';

const _usage = '''
dart run evaluation/slm/planner_eval/planner_eval.dart
  --dataset FILE       JSONL cases (see docs/research/planner-eval/)
  --model-file FILE    the GGUF the server loaded; its SHA-256 is recorded
  --out DIR            a new directory for manifest, results and summary
  [--catalog NAME]     weather | shipped | controlledSoil (default shipped)
  [--planner NAME]     topic (the app's, default) | graph (the older JSON plan)
  [--endpoint URL]     default http://127.0.0.1:8080
  [--repeats N]        default 1; decoding is greedy
  [--held-out yes]     required for test cases, after everything is frozen''';

Future<void> main(List<String> arguments) async {
  try {
    await _run(_options(arguments));
  } on _Refused catch (error) {
    stderr.writeln(error.message);
    exitCode = 2;
  } on IOException catch (error) {
    stderr.writeln('The run stopped and its results are incomplete: $error');
    exitCode = 1;
  }
}

Future<void> _run(Map<String, String> options) async {
  final dataset = File(options['dataset']!);
  final items = [
    for (final line in dataset.readAsLinesSync())
      if (line.trim().isNotEmpty) jsonDecode(line) as Row,
  ];
  final profile = CatalogProfile.values.byName(options['catalog'] ?? 'shipped');
  final planner = options['planner'] ?? 'topic';
  if (!const {'topic', 'graph'}.contains(planner)) throw _Refused(_usage);
  if (planner == 'topic' && profile == CatalogProfile.controlledSoil) {
    throw const _Refused('The synthetic Soil operation has no topic.');
  }
  final repeats = int.parse(options['repeats'] ?? '1');
  final commit = await _git(['rev-parse', 'HEAD']);
  final dirty = (await _git(['status', '--porcelain'])).isNotEmpty;
  _requireRunnable(items, dirty: dirty, heldOut: options['held-out'] == 'yes');

  final out = Directory(options['out']!);
  if (out.existsSync()) {
    throw _Refused('${out.path} exists. Results are never overwritten.');
  }
  final inference = HttpSlmInference(
    endpoint: Uri.parse(options['endpoint'] ?? 'http://127.0.0.1:8080'),
  );
  final server = await inference.properties();
  out.createSync(recursive: true);
  void write(String name, Object? value) =>
      File('${out.path}/$name')
          .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(value));

  write('manifest.json', {
    'startedAt': DateTime.now().toUtc().toIso8601String(),
    'repository': {'commit': commit, 'dirty': dirty},
    'dataset': {
      'sha256': await _sha256(dataset),
      'cases': items.length,
      'splits': {for (final item in items) item['split']}.toList(),
      'reviewed': items.where(_reviewed).length,
    },
    'model': {
      'file': File(options['model-file']!).uri.pathSegments.last,
      'sha256': await _sha256(File(options['model-file']!)),
    },
    'server': server,
    'decoding': inference.settings,
    'catalog': {
      'profile': profile.name,
      'operations': [for (final s in operationsFor(profile)) s.id.value],
    },
    'planner': planner,
    'repeats': repeats,
    'scope':
        'Server-side Planner accuracy. Latency, deadlines and memory must be '
        'measured on the phone.',
  });

  final rows = <Row>[];
  final sink = File('${out.path}/results.jsonl').openWrite();
  try {
    for (final item in items) {
      for (var repeat = 1; repeat <= repeats; repeat++) {
        final row = await _runCase(item, repeat, profile, inference, planner);
        rows.add(row);
        sink.writeln(jsonEncode(row));
      }
    }
  } finally {
    await sink.close();
  }
  final summary = summarize(rows);
  write('summary.json', summary);
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert(summary['overall']),
  );
}

/// Held-out cases answer one question once. Running them on unreviewed labels
/// or uncommitted code would spend them on a result nobody can reproduce.
void _requireRunnable(
  List<Row> items, {
  required bool dirty,
  required bool heldOut,
}) {
  final problems = datasetProblems(items);
  if (items.isEmpty) problems.add('The dataset has no cases.');
  if (problems.isEmpty && items.any((item) => item['split'] == 'test')) {
    if (!heldOut) problems.add('Test cases need --held-out yes.');
    if (dirty) problems.add('Commit all changes before a held-out run.');
    final pending = items.where((item) => !_reviewed(item)).length;
    if (pending > 0) problems.add('$pending cases have no agreed review.');
  }
  if (problems.isNotEmpty) throw _Refused(problems.join('\n'));
}

bool _reviewed(Row item) {
  final review = item['review'];
  return review is Row &&
      review['a'] != null &&
      review['b'] != null &&
      review['final'] != null;
}

Future<Row> _runCase(
  Row item,
  int repeat,
  CatalogProfile profile,
  HttpSlmInference inference,
  String planner,
) async {
  final turn = ResolvedTurn(
    turnId: 'eval-${item['id']}',
    revision: 1,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'eval-1',
  );
  final catalog = OperationCatalog(
    turnId: turn.turnId,
    revision: turn.revision,
    mode: turn.mode,
    policyVersion: turn.policyVersion,
    version: 1,
    operations: operationsFor(profile),
  );
  final present = presentSlots(
    (item['context'] as List<Object?>? ?? const []).cast<String>(),
  );
  final inputs = [
    for (final slot in slotTypes.entries)
      PlanningInput(
        name: slot.key,
        type: slot.value,
        present: present.contains(slot.key),
      ),
  ];

  PlannerProposal? proposal;
  PlannerFailureCode? failure;
  PlanValidationResult? validation;
  SlmMetrics? metrics;
  try {
    proposal =
        await (planner == 'graph'
                ? LocalSlmPlanner(
                    inference: inference,
                    onMetrics: (value) => metrics = value,
                  )
                : TopicSlmPlanner(
                    inference: inference,
                    topics: plannerTopics,
                    onMetrics: (value) => metrics = value,
                  ))
            .propose(
              PlanningRequest(
                turn: turn,
                question: (item['query'] as String).trim(),
                catalog: catalog,
                inputs: inputs,
                locale: switch (item['lang']) {
                  'si' => 'si-LK',
                  'ta' => 'ta-LK',
                  _ => 'en-LK',
                },
                deadline: DateTime.now().add(const Duration(minutes: 5)),
                cancellation: Completer<void>().future,
              ),
            );
    validation = PlanValidator().validate(
      ValidatePlanRequest(
        proposal: proposal,
        turn: turn,
        catalog: catalog,
        inputs: inputs,
      ),
    );
  } on PlannerException catch (error) {
    failure = error.code;
  }

  final declined = failure == PlannerFailureCode.unsupportedRequest;
  final accepted =
      validation != null && validation.status != PlanValidationStatus.invalid;
  return {
    'id': item['id'],
    'group': item['group'] ?? item['id'],
    'lang': item['lang'],
    'tags': item['tags'],
    'repeat': repeat,
    'validFirst': accepted || declined,
    // The app plans from keywords whenever the model gives no usable plan.
    'keywordFallback': !accepted,
    'failure': declined ? null : failure?.name,
    'validation': validation?.status.name,
    'issues': [
      for (final issue in validation?.issues ?? const <PlanValidationIssue>[])
        issue.code.name,
    ],
    ...score(
      expectedFor(item, profile),
      profile,
      proposal: proposal,
      declined: declined,
    ),
    'promptTokens': metrics?.promptTokens,
    'outputTokens': metrics?.outputTokens,
    'finishReason': inference.lastFinishReason,
    'serverError': inference.lastError,
    // Permitted because cases are synthetic or consented. The query is not
    // repeated here.
    'proposal': inference.lastOutput,
  };
}

Map<String, String> _options(List<String> arguments) {
  const known = {
    'dataset',
    'model-file',
    'out',
    'catalog',
    'planner',
    'endpoint',
    'repeats',
    'held-out',
  };
  final options = <String, String>{};
  for (var i = 0; i < arguments.length; i += 2) {
    final name = arguments[i].replaceFirst('--', '');
    if (!known.contains(name) || i + 1 == arguments.length) {
      throw _Refused('Unexpected ${arguments[i]}\n$_usage');
    }
    options[name] = arguments[i + 1];
  }
  for (final name in ['dataset', 'model-file', 'out']) {
    if (!options.containsKey(name)) throw _Refused('Missing --$name\n$_usage');
  }
  return options;
}

Future<String> _sha256(File file) async =>
    '${await sha256.bind(file.openRead()).first}';

Future<String> _git(List<String> arguments) async {
  final result = await Process.run('git', arguments);
  if (result.exitCode != 0) throw _Refused('git failed: ${result.stderr}');
  return (result.stdout as String).trim();
}

final class _Refused implements Exception {
  const _Refused(this.message);
  final String message;
}
