import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../safety/restricted_pesticides.dart';

/// Kinds of finding with a fixed meaning. Any other kind is only a label.
const chemicalControlKind = 'chemical_control';
const doseNoteKind = 'dose_note';
const howToConfirmKind = 'how_to_confirm';

/// The findings of one result that an answer shows.
typedef ShownFindings = ({
  List<Finding> findings,

  /// How many products the source lists, shown or not, by subject.
  Map<String, int> productsListed,

  /// Whether something that matters was left out.
  bool shortened,
});

/// Chooses what fits in an answer. The writer, the Judge and the language-model
/// step all call this one function, so they cannot disagree about what is shown.
///
/// - Details go first. Then products go, down to one, and then facts.
/// - Products are alternatives, so [maxProducts] are enough. Any other amount,
///   such as a fertilizer schedule, is a set of steps: all are shown, or none.
/// - A remark on an amount (`dose_note`) holds limits on its use, so it is
///   shown with that amount and never without it.
/// - A finding that names a restricted pesticide is never shown.
/// - [holdDoses] leaves out every amount, while the cause is not settled.
ShownFindings selectFindings(
  List<Finding> all, {
  bool holdDoses = false,
  int maxProducts = 3,
  int maxChars = 2000,
  int maxLines = 14,
}) {
  final allowed = [
    for (final f in all)
      if (!namesRestrictedPesticide('${f.subject} ${f.line}')) f,
  ];
  final facts = [
    for (final f in allowed)
      if (!f.isDose && f.isEssential) f,
  ];
  final details = [
    for (final f in allowed)
      if (!f.isDose && !f.isEssential) f,
  ];
  final amounts = [
    for (final f in allowed)
      if (f.isDose && f.kind != doseNoteKind && !holdDoses) f,
  ];
  final listed = [
    for (final f in amounts)
      if (f.kind == chemicalControlKind) f,
  ];
  final products = listed.take(maxProducts).toList();
  var steps = [
    for (final f in amounts)
      if (f.kind != chemicalControlKind) f,
  ];
  var shortened = false;

  List<Finding> chosen() {
    final doses = [...products, ...steps];
    bool belongs(Finding note) => doses.any(
      (dose) =>
          dose.subject == note.subject &&
          dose.evidenceIds.any(note.evidenceIds.contains),
    );
    return [
      ...facts,
      ...details,
      ...doses,
      for (final f in allowed)
        if (f.kind == doseNoteKind && belongs(f)) f,
    ];
  }

  bool tooLong() {
    final now = chosen();
    final chars = now.fold(0, (sum, f) => sum + f.line.length + 1);
    return now.length > maxLines || chars > maxChars;
  }

  while (tooLong()) {
    if (details.isNotEmpty) {
      details.removeLast();
      continue;
    }
    shortened = true;
    if (products.length > 1) {
      products.removeLast();
    } else if (facts.length > 1) {
      facts.removeLast();
    } else if (products.isNotEmpty) {
      products.clear();
    } else if (steps.isNotEmpty) {
      steps = [];
    } else {
      break;
    }
  }
  final counts = <String, int>{};
  for (final f in listed) {
    counts[f.subject] = (counts[f.subject] ?? 0) + 1;
  }
  return (findings: chosen(), productsListed: counts, shortened: shortened);
}

/// Gaps after which a pest or a disease is not settled.
const _open = {
  'pest.uncertain',
  'pest.no_match',
  'disease.low_confidence',
  'disease.ambiguous_topic',
  'disease.pest_suspected',
  'disease.unknown_topic',
};

/// Whether the amounts in [result] must wait, because it is linked to other
/// tasks and one of them has not settled what the pest or disease is.
///
/// Two tasks are linked when one uses the result of the other.
bool holdsDoses(WorkflowSnapshot snapshot, String taskId) {
  final group = {taskId};
  var grown = true;
  while (grown) {
    final before = group.length;
    for (final task in snapshot.tasks) {
      final near = {task.taskId, ...task.dependencies};
      if (near.any(group.contains)) group.addAll(near);
    }
    grown = group.length > before;
  }
  final results = [
    for (final id in group)
      if (snapshot.acceptedResults[id] case final result?
          when _names.contains(_agentOf(result)))
        result,
  ];
  return results.length > 1 &&
      results.any(
        (result) =>
            _agentOf(result) != 'soil' &&
            (result.gaps.any(_open.contains) ||
                result.findings.any((f) => f.kind == howToConfirmKind)),
      );
}

const _names = {'pest', 'disease', 'soil'};
String _agentOf(TaskOutcome result) =>
    result.correlation.operationId.value.split('.').first;
