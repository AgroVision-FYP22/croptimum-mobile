import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../evaluation/slm/planner_benchmark.dart';
import '../../../evaluation/slm/smoke_cases.dart';

void main() {
  test(
    'scores format, operations, literal arguments, and graph separately',
    () {
      final expected = decodeCompactSmokePlan('["p",["wf","tom"],["si","@0"]]');
      final wrongDate = scorePlannerProposal(
        expected,
        decodeCompactSmokePlan('["p",["wf","today"],["si","@0"]]'),
      );
      expect(wrongDate, {
        'formatValid': true,
        'correctOperations': true,
        'correctArguments': false,
        'correctGraph': false,
      });
      final wrongDependency = scorePlannerProposal(
        expected,
        decodeCompactSmokePlan('["p",["wf","tom"],["si","@1"]]'),
      );
      expect(wrongDependency['correctArguments'], true);
      expect(wrongDependency['correctGraph'], false);
      final reordered = scorePlannerProposal(
        expected,
        decodeCompactSmokePlan('["p",["si","@1"],["wf","tom"]]'),
      );
      expect(reordered['correctGraph'], true);
      expect(scorePlannerProposal(expected, null)['formatValid'], false);
    },
  );

  test('runs all language fixtures through one host and keeps unknown metrics null', () async {
    final scripted = {
      for (final fixture in smokeFixtures) fixture.input: fixture.output,
    };
    final backend = ScriptedSlmBackend(
      respond: (request, _) =>
          SlmGeneration(output: scripted[request.input]!, outputTokens: 10),
    );
    final host = LocalSlmHost(backend)
      ..updateActivity((chatOpen: true, turnActive: false));
    addTearDown(host.close);
    final report = await const PlannerBenchmark(decode: decodeCompactSmokePlan)
        .run(host, smokeCases(), configuration: {'runtime': 'scripted'});
    final rows = report['runs']! as List<Map<String, Object?>>;
    expect(rows.map((row) => row['correctGraph']), everyElement(true));
    expect(rows.map((row) => row['language']).toSet(), hasLength(4));
    expect(rows.first['modelLoadUs'], isNotNull);
    expect(rows.skip(1).map((row) => row['modelLoadUs']), everyElement(isNull));
    expect(rows.map((row) => row['peakAppMemoryBytes']), everyElement(isNull));
    expect(backend.loads, 1);
  });
}
