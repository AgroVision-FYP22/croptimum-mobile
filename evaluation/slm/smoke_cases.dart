import 'dart:convert';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';

import 'planner_benchmark.dart';

const _instructions =
    'Return a compact plan in JSON. Start the array with '
    '"p". Available operations are wf (forecast, argument "tom" for tomorrow), '
    'di (identify disease from the attached leaf photo), and si (interpret '
    'soil using the referenced forecast). Write a dependency as "@0" for '
    'the first task. Use the attached photo and selected field when relevant.';

const smokeFixtures =
    <({String id, String language, String input, String output})>[
      (
        id: 'en-independent',
        language: 'English',
        input: 'I attached a leaf photo. Identify the disease and give tomorrow’s forecast.',
        output: '["p",["di"],["wf","tom"]]',
      ),
      (
        id: 'si-forecast',
        language: 'Sinhala',
        input: 'හෙට වැසි වහීද?',
        output: '["p",["wf","tom"]]',
      ),
      (
        id: 'ta-forecast',
        language: 'Tamil',
        input: 'நாளை மழை பெய்யுமா?',
        output: '["p",["wf","tom"]]',
      ),
      (
        id: 'mixed-dependency',
        language: 'English and Sinhala',
        input: 'හෙට weather forecast එක බලලා ඒක අනුව soil තත්ත්වය කියන්න.',
        output: '["p",["wf","tom"],["si","@0"]]',
      ),
    ];

List<PlannerBenchmarkCase> smokeCases() => [
  for (final fixture in smokeFixtures)
    PlannerBenchmarkCase(
      id: fixture.id,
      language: fixture.language,
      request: SlmRequest(
        role: SlmRole.planner,
        instructions: _instructions,
        input: fixture.input,
        maxOutputTokens: 64,
        timeout: const Duration(seconds: 30),
      ),
      expected: decodeCompactSmokePlan(fixture.output),
    ),
];

/// Codec for these benchmark fixtures. Keep it separate from the Planner's
/// eventual wire format and deterministic validator.
List<PlannerOperation> decodeCompactSmokePlan(String output) {
  final value = jsonDecode(output);
  if (value is! List || value.isEmpty || value.first != 'p') {
    throw const FormatException('Expected a compact task proposal.');
  }
  return [for (final task in value.skip(1)) _decodeTask(task)];
}

PlannerOperation _decodeTask(Object? raw) {
  if (raw is! List || raw.isEmpty || raw.any((item) => item is! String)) {
    throw const FormatException(
      'Expected an operation and positional arguments.',
    );
  }
  final arguments = <String, String>{};
  final dependencies = <String, int>{};
  for (var index = 1; index < raw.length; index++) {
    final value = raw[index] as String;
    if (value.startsWith('@')) {
      final dependency = int.tryParse(value.substring(1));
      if (dependency == null || dependency < 0) {
        throw const FormatException('Invalid dependency reference.');
      }
      dependencies['$index'] = dependency;
      // Keep dependency positions so a link cannot replace a literal argument.
      arguments['$index'] = '@';
    } else {
      arguments['$index'] = value;
    }
  }
  return (
    operation: raw.first as String,
    arguments: arguments,
    dependencies: dependencies,
  );
}
