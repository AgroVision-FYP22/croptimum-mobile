import 'package:croptimum_local_ai/croptimum_local_ai.dart';

/// Normalize a model's proposal before scoring it. Dependencies refer to
/// indices in the decoded list. The codec stays outside the production host.
typedef PlannerOperation = ({
  String operation,
  Map<String, String> arguments,
  Map<String, int> dependencies,
});

typedef PlannerOutputDecoder = List<PlannerOperation> Function(String output);

final class PlannerBenchmarkCase {
  const PlannerBenchmarkCase({
    required this.id,
    required this.language,
    required this.request,
    required this.expected,
  });

  final String id;
  final String language;
  final SlmRequest request;
  final List<PlannerOperation> expected;
}

final class PlannerBenchmark {
  const PlannerBenchmark({required this.decode});

  final PlannerOutputDecoder decode;

  Future<Map<String, Object?>> run(
    SlmInference inference,
    Iterable<PlannerBenchmarkCase> cases, {
    required Map<String, String> configuration,
    int repetitions = 1,
  }) async {
    if (repetitions < 1) throw ArgumentError.value(repetitions, 'repetitions');
    final fixtures = cases.toList();
    final runs = <Map<String, Object?>>[];
    for (var repeat = 0; repeat < repetitions; repeat++) {
      for (final fixture in fixtures) {
        final result = await inference.infer(fixture.request);
        List<PlannerOperation>? proposal;
        if (result is SlmSuccess) {
          try {
            proposal = decode(result.output);
          } on FormatException {
            // The result counts as an invalid first proposal.
          }
        }
        final scores = scorePlannerProposal(fixture.expected, proposal);
        runs.add({
          'case': fixture.id,
          'language': fixture.language,
          'repetition': repeat + 1,
          'failure': result is SlmFailure ? result.reason.name : null,
          ...scores,
          ..._metrics(result.metrics),
        });
      }
    }
    return {'configuration': configuration, 'runs': runs};
  }
}

Map<String, bool> scorePlannerProposal(
  List<PlannerOperation> expected,
  List<PlannerOperation>? actual,
) {
  final operations =
      actual != null &&
      _sameOperations(expected, actual, compareArguments: false);
  final arguments =
      actual != null &&
      operations &&
      _sameOperations(expected, actual, compareArguments: true);
  return {
    'formatValid': actual != null,
    'correctOperations': operations,
    'correctArguments': arguments,
    'correctGraph': arguments && _sameGraph(expected, actual),
  };
}

bool _sameOperations(
  List<PlannerOperation> expected,
  List<PlannerOperation> actual, {
  required bool compareArguments,
}) {
  if (actual.length != expected.length) return false;
  final remaining = actual.toList();
  for (final task in expected) {
    final index = remaining.indexWhere(
      (other) =>
          task.operation == other.operation &&
          (!compareArguments || _sameArguments(task, other)),
    );
    if (index == -1) return false;
    remaining.removeAt(index);
  }
  return true;
}

bool _sameArguments(PlannerOperation a, PlannerOperation b) =>
    a.arguments.length == b.arguments.length &&
    a.arguments.entries.every((entry) => b.arguments[entry.key] == entry.value);

bool _sameGraph(
  List<PlannerOperation> expected,
  List<PlannerOperation> actual,
) {
  // Match nodes by their operation and arguments, then verify the edges
  // without requiring independent tasks to appear in the same order.
  final mapping = <int>[];
  final used = <int>{};
  bool extend() {
    final index = mapping.length;
    if (index == expected.length) return true;
    final task = expected[index];
    for (var candidate = 0; candidate < actual.length; candidate++) {
      final other = actual[candidate];
      if (used.contains(candidate) ||
          task.operation != other.operation ||
          !_sameArguments(task, other) ||
          task.dependencies.length != other.dependencies.length ||
          other.dependencies.containsValue(candidate)) {
        continue;
      }
      var compatible = true;
      for (var earlier = 0; earlier < index && compatible; earlier++) {
        final mapped = mapping[earlier];
        compatible =
            _sameEdgesTo(task, other, earlier, mapped) &&
            _sameEdgesTo(expected[earlier], actual[mapped], index, candidate);
      }
      if (!compatible) continue;
      mapping.add(candidate);
      used.add(candidate);
      if (extend()) return true;
      used.remove(candidate);
      mapping.removeLast();
    }
    return false;
  }

  return extend();
}

bool _sameEdgesTo(
  PlannerOperation a,
  PlannerOperation b,
  int aIndex,
  int bIndex,
) => {...a.dependencies.keys, ...b.dependencies.keys}.every(
  (port) =>
      (a.dependencies[port] == aIndex) == (b.dependencies[port] == bIndex),
);

Map<String, Object?> _metrics(SlmMetrics metrics) => {
  'elapsedUs': metrics.elapsed.inMicroseconds,
  'queueUs': metrics.queue.inMicroseconds,
  'modelLoadUs': metrics.modelLoad?.inMicroseconds,
  'prefillUs': metrics.prefill?.inMicroseconds,
  'decodeUs': metrics.decode?.inMicroseconds,
  'timeToFirstTokenUs': metrics.timeToFirstToken?.inMicroseconds,
  'promptTokens': metrics.promptTokens,
  'outputTokens': metrics.outputTokens,
  'peakAppMemoryBytes': metrics.peakAppMemoryBytes,
  'checkpointPath': metrics.checkpointPath,
  'checkpointUs': metrics.checkpointTime?.inMicroseconds,
  'reusedPromptTokens': metrics.reusedPromptTokens,
};
