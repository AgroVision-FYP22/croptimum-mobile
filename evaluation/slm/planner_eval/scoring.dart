import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'eval_config.dart';

typedef Row = Map<String, Object?>;

enum OutcomeKind { dispatch, clarify, decline, unscorable }

/// What a correct Planner does with one case under one catalog.
final class Expected {
  const Expected(this.kind, {this.operations = const {}, this.slot, this.why});

  final OutcomeKind kind;
  final Set<String> operations;
  final String? slot;

  /// Why a case cannot be scored.
  final String? why;
}

List<({String name, Map<String, Object?> args})> needsOf(Row item) => [
  for (final need in (item['gold'] as Row)['needs'] as List<Object?>? ?? [])
    if (need is Row)
      (
        name: need['need'] as String,
        args: (need['args'] as Row?) ?? const <String, Object?>{},
      )
    else
      (name: need as String, args: const <String, Object?>{}),
];

List<String> _strings(Object? value) =>
    (value as List<Object?>? ?? const []).cast<String>();

Expected expectedFor(Row item, CatalogProfile profile) {
  final gold = item['gold'] as Row;
  final specs = {for (final s in operationsFor(profile)) s.id.value: s};
  final present = presentSlots(_strings(item['context']));
  final operations = {
    for (final need in needsOf(item))
      ?operationForNeed(need.name, need.args, profile),
  };
  // A consumed value must come from its producer, so the producer is expected
  // even when the reviewer listed only the consuming need.
  for (final id in operations.toList()) {
    for (final port in specs[id]!.inputs.where((port) => port.required)) {
      for (final producer in specs.values) {
        if (producer.outputType == port.type) operations.add(producer.id.value);
      }
    }
  }
  if (gold['unsupported'] == true || operations.isEmpty) {
    return const Expected(OutcomeKind.decline);
  }

  final missing = {
    for (final id in operations)
      for (final port in specs[id]!.inputs)
        if (port.required)
          for (final slot in slotTypes.entries)
            if (slot.value == port.type && !present.contains(slot.key))
              slot.key,
  };
  final clarify = gold['clarify'] as String?;
  if (clarify != null) {
    final slot = slotForMissingFact[clarify];
    return missing.contains(slot)
        ? Expected(OutcomeKind.clarify, slot: slot)
        : const Expected(
            OutcomeKind.unscorable,
            why: 'The missing fact is not an input of this catalog.',
          );
  }
  if (missing.isNotEmpty) {
    return Expected(
      OutcomeKind.unscorable,
      why: 'Required input missing but not labelled: ${missing.join(', ')}.',
    );
  }
  return Expected(OutcomeKind.dispatch, operations: operations);
}

/// Scores one proposal. A null metric does not apply to the case.
Row score(
  Expected expected,
  CatalogProfile profile, {
  PlannerProposal? proposal,
  bool declined = false,
}) {
  final actual = declined
      ? OutcomeKind.decline.name
      : proposal?.action.name ?? 'none';
  final result = <String, Object?>{
    'expected': expected.kind.name,
    'actual': actual,
    if (expected.why != null) 'unscorable': expected.why,
  };
  switch (expected.kind) {
    case OutcomeKind.unscorable:
      return result;
    case OutcomeKind.decline:
      return result
        ..['declineCorrect'] = declined
        ..['outcomeCorrect'] = declined;
    case OutcomeKind.clarify:
      final correct =
          proposal?.action == PlannerAction.clarify &&
          proposal?.clarificationSlot == expected.slot;
      return result
        ..['clarifyCorrect'] = correct
        ..['outcomeCorrect'] = correct;
    case OutcomeKind.dispatch:
      final tasks = proposal?.tasks ?? const <ProposedTask>[];
      final proposed = [for (final task in tasks) task.operationId.value];
      final hits = proposed.toSet().intersection(expected.operations).length;
      final operations =
          hits == expected.operations.length && proposed.length == hits;
      final links = _links(tasks, profile);
      final dependent = _hasDependency(expected.operations, profile);
      return result
        ..['operationPrecision'] = proposed.isEmpty
            ? 0.0
            : hits / proposed.length
        ..['operationRecall'] = hits / expected.operations.length
        ..['extraTasks'] = proposed.length - hits
        ..['operationsCorrect'] = operations
        ..['bindingsCorrect'] = operations && links.bindings
        ..['dependenciesCorrect'] = dependent
            ? operations && links.dependencies
            : null
        ..['outcomeCorrect'] =
            operations && links.bindings && links.dependencies;
  }
}

bool _hasDependency(Set<String> operations, CatalogProfile profile) {
  final specs = operationsFor(profile);
  return specs
      .where((spec) => operations.contains(spec.id.value))
      .any(
        (spec) => spec.inputs.any(
          (port) => specs.any((other) => other.outputType == port.type),
        ),
      );
}

/// Whether slots feed the right ports, and task outputs the right consumers.
({bool bindings, bool dependencies}) _links(
  List<ProposedTask> tasks,
  CatalogProfile profile,
) {
  final specs = {for (final s in operationsFor(profile)) s.id: s};
  final outputs = {
    for (final task in tasks) task.id: specs[task.operationId]?.outputType,
  };
  var bindings = true;
  var dependencies = true;
  for (final task in tasks) {
    for (final port in specs[task.operationId]?.inputs ?? <InputPortSpec>[]) {
      final binding = task.inputs[port.name];
      final fromTask = specs.values.any((s) => s.outputType == port.type);
      final correct = switch (binding?.sourceKind) {
        InputSourceKind.turnInput =>
          !fromTask && slotTypes[binding!.sourceId] == port.type,
        InputSourceKind.taskOutput =>
          fromTask &&
              binding!.sourceId != task.id &&
              outputs[binding.sourceId] == port.type,
        InputSourceKind.absentOptional || null => !port.required,
      };
      if (fromTask) {
        dependencies &= correct;
      } else {
        bindings &= correct;
      }
    }
  }
  return (bindings: bindings, dependencies: dependencies);
}

/// Problems that make a dataset unusable. An empty list means it can be run.
List<String> datasetProblems(List<Row> items) {
  final problems = <String>[];
  final ids = <String>{};
  final splitOfGroup = <String, String>{};
  for (final item in items) {
    final id = '${item['id']}';
    void check(bool ok, String message) {
      if (!ok) problems.add('$id: $message');
    }

    check(item['id'] is String && ids.add(id), 'missing or repeated id');
    check(
      item['query'] is String && (item['query'] as String).trim().isNotEmpty,
      'empty query',
    );
    check(
      const {'en', 'si', 'ta', 'mixed'}.contains(item['lang']),
      'unknown lang ${item['lang']}',
    );
    check(
      const {'dev', 'test', 'smoke'}.contains(item['split']),
      'unknown split ${item['split']}',
    );
    final split = '${item['split']}';
    final group = '${item['group'] ?? id}';
    check(
      splitOfGroup.putIfAbsent(group, () => split) == split,
      'group $group appears in two splits',
    );
    for (final fact in _strings(item['context'])) {
      check(
        contextVocabulary.contains(fact.split(':').first),
        'unknown context fact $fact',
      );
    }
    final gold = item['gold'];
    if (gold is! Row) {
      problems.add('$id: missing gold label');
      continue;
    }
    for (final need in needsOf(item)) {
      check(needVocabulary.contains(need.name), 'unknown need ${need.name}');
    }
    final clarify = gold['clarify'];
    check(
      clarify == null || contextVocabulary.contains(clarify),
      'unknown clarify fact $clarify',
    );
  }
  return problems;
}

const _rates = [
  'validFirst',
  'outcomeCorrect',
  'operationsCorrect',
  'operationPrecision',
  'operationRecall',
  'bindingsCorrect',
  'dependenciesCorrect',
  'clarifyCorrect',
  'declineCorrect',
  'keywordFallback',
];

/// Too few independent groups give a meaningless interval. The campaign
/// protocol uses the same minimum.
const minGroupsForInterval = 8;

Row summarize(List<Row> rows) {
  Map<String, Row> by(Iterable<String> Function(Row) keys) => {
    for (final key in ({for (final row in rows) ...keys(row)}.toList()..sort()))
      key: _block(rows.where((row) => keys(row).contains(key)).toList()),
  };
  return {
    'overall': _block(rows),
    'byLanguage': by((row) => ['${row['lang']}']),
    'byTag': by((row) => _strings(row['tags'])),
  };
}

Row _block(List<Row> rows) {
  Map<String, int> count(Object? Function(Row) key) {
    final counts = <String, int>{};
    for (final value in rows.map(key).nonNulls) {
      counts.update('$value', (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  return {
    'rows': rows.length,
    'groups': {for (final row in rows) row['group']}.length,
    for (final metric in _rates) metric: _rate(rows, metric),
    'failures': count((row) => row['failure']),
    'expectedToActual': count((r) => '${r['expected']} -> ${r['actual']}'),
    'unscorable': count((row) => row['unscorable']),
  };
}

double _number(Object? value) => switch (value) {
  true => 1,
  false => 0,
  final num number => number.toDouble(),
  _ => throw ArgumentError.value(value),
};

Row? _rate(List<Row> rows, String metric) {
  final groups = <Object?, List<double>>{};
  for (final row in rows) {
    if (row[metric] case final value?) {
      groups.putIfAbsent(row['group'], () => []).add(_number(value));
    }
  }
  if (groups.isEmpty) return null;
  final values = groups.values.toList();
  double mean(Iterable<List<double>> sample) {
    final all = sample.expand((group) => group);
    return all.reduce((a, b) => a + b) / all.length;
  }

  List<double>? interval;
  if (values.length >= minGroupsForInterval) {
    // Resample whole groups: paraphrases and repeats are not independent.
    final random = Random(7);
    final means = [
      for (var i = 0; i < 2000; i++)
        mean([for (final _ in values) values[random.nextInt(values.length)]]),
    ]..sort();
    interval = [means[50], means[1949]];
  }
  return {
    'value': mean(values),
    'n': values.expand((group) => group).length,
    'ci95': interval,
  };
}
