import 'dart:convert';
import 'dart:io';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';

import 'planner_benchmark.dart';
import 'smoke_cases.dart';

Future<void> main() async {
  final replies = {
    for (final fixture in smokeFixtures) fixture.input: fixture.output,
  };
  final host = LocalSlmHost(
    ScriptedSlmBackend(
      respond: (request, _) {
        final reply = replies[request.input]!;
        return SlmGeneration(output: reply, outputTokens: reply.runes.length);
      },
    ),
  )..updateActivity((chatOpen: true, turnActive: false));
  try {
    final report = await const PlannerBenchmark(decode: decodeCompactSmokePlan)
        .run(host, smokeCases(), configuration: {'runtime': 'scripted smoke'});
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } finally {
    await host.close();
  }
}
