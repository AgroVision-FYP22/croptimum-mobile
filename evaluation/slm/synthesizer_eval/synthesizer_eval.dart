import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_agents/src/finalization/lost_content.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../planner_eval/http_slm_inference.dart';

/// Measures how often the Synthesizer's wording is kept, why not, what it
/// loses or adds, and how long it takes.
///
///     dart run evaluation/slm/synthesizer_eval/synthesizer_eval.dart \
///       CASES.jsonl MODE SERVER OUT.jsonl [ADAPTER_SCALE]
///
/// MODE is `shipped` (the real [SlmFinalizer]), `rewrite:PROMPT.txt` (another
/// prompt for the same whole rewrite), `each:PROMPT.txt` (one call for each
/// finding) or `opening:PROMPT.txt` (a short opening above the checked text).
Future<void> main(List<String> args) async {
  final [cases, mode, server, out, ...rest] = args;
  final scale = rest.isEmpty ? 0.0 : double.parse(rest.first);
  final model = _Recorder(
    HttpSlmInference(endpoint: Uri.parse(server), adapterScale: scale),
  );
  final rows = <Map<String, Object?>>[];
  for (final line in File(cases).readAsLinesSync()) {
    final example = jsonDecode(line) as Map<String, Object?>;
    model.calls.clear();
    final checked = example['checked'] as String;
    final findings = [
      for (final f in example['findings'] as List)
        (f as List).cast<String>().join('\n'),
    ];
    final result = await _run(mode, checked, findings, model);
    rows.add({
      'id': example['id'],
      'kinds': example['kinds'],
      ...result,
      'calls': [...model.calls],
      'checked': checked,
    });
  }
  File(out).writeAsStringSync(rows.map((r) => '${jsonEncode(r)}\n').join());
  stdout.writeln(jsonEncode(_summary(mode, rows)));
}

Future<Map<String, Object?>> _run(
  String mode,
  String checked,
  List<String> findings,
  _Recorder model,
) async {
  final [kind, ...path] = mode.split(':');
  final prompt = path.isEmpty ? null : File(path.single).readAsStringSync();
  switch (kind) {
    case 'shipped' || 'rewrite':
      model.synthesisPrompt = prompt;
      final proposal =
          await SlmFinalizer(
            inference: model,
            evidenceGate: _Gate(checked),
          ).synthesizeAndJudge(
            snapshot: _snapshot(findings.length),
            gaps: const [],
            locale: 'en-LK',
            deadline: DateTime.now().add(const Duration(minutes: 2)),
            cancellation: Completer<void>().future,
          );
      final wording = model.calls.first['output'] as String? ?? '';
      final comparison = _compare(checked, wording);
      return {
        'delivered': proposal.finalText,
        'kept': proposal.finalText != null && comparison['reason'] == null,
        ...comparison,
      };
    case 'each':
      final parts = <String>[];
      var kept = 0;
      for (final finding in findings) {
        final wording = await model.ask(prompt!, finding, 300);
        final ok =
            !losesContent(finding, wording) && !addsContent(finding, wording);
        if (ok && wording.trim() != finding) kept++;
        parts.add(ok ? wording.trim() : finding);
      }
      final notes = checked.substring(findings.join('\n').length).trim();
      final delivered = [...parts, if (notes.isNotEmpty) notes].join('\n');
      return {
        'delivered': delivered,
        'kept': kept == findings.length,
        'keptFindings': kept,
        ..._compare(checked, delivered),
        'changed': _changed(checked, delivered),
      };
    case 'opening':
      final opening = await model.ask(prompt!, checked, 60);
      return {
        'delivered': '$opening\n\n$checked',
        'opening': opening,
        'kept': true,
        'reason': null,
        'addedWords': _addedWords(checked, opening),
        'addedNumbers': _numbers(opening)
            .difference(_numbers(checked))
            .toList(),
      };
  }
  throw ArgumentError(mode);
}

/// What the shipped check says about a rewording, and in detail.
Map<String, Object?> _compare(String checked, String wording) {
  final lost = _numbers(checked).difference(_numbers(wording));
  final added = _numbers(wording).difference(_numbers(checked));
  final loses = losesContent(checked, wording);
  final adds = addsContent(checked, wording);
  final refused = wording.length > 4096 || loses || adds;
  return {
    'reason': !refused
        ? null
        : lost.isNotEmpty
        ? 'lost number'
        : added.isNotEmpty
        ? 'added number'
        : loses
        ? 'lost sentence, source or sense'
        : 'added word',
    'lostNumbers': lost.toList(),
    'addedNumbers': added.toList(),
    'loses': loses,
    'addedWords': _addedWords(checked, wording),
    'exactCopy': wording.trim() == checked.trim(),
    'changed': _changed(checked, wording),
  };
}

/// The share of words that differ, from 0 (a copy) to 1, by longest common
/// subsequence. Line breaks and case do not count.
double _changed(String checked, String wording) {
  List<String> words(String text) =>
      text.toLowerCase().split(RegExp(r'\s+')).where((w) => w != '').toList();
  final a = words(checked), b = words(wording);
  var row = List.filled(b.length + 1, 0);
  for (final x in a) {
    final next = List.filled(b.length + 1, 0);
    for (var j = 0; j < b.length; j++) {
      next[j + 1] = x == b[j] ? row[j] + 1 : max(row[j + 1], next[j]);
    }
    row = next;
  }
  final total = a.length + b.length;
  return total == 0 ? 0 : 1 - 2 * row.last / total;
}

Set<String> _numbers(String text) => {
  for (final m in RegExp(
    r'\d+(?:\.\d+)?',
  ).allMatches(text.replaceAll(RegExp(r'(?<=\d),(?=\d{3})'), '')))
    double.parse(m[0]!).toString(),
};

/// Words of [wording] whose first five letters appear nowhere in [checked]: a
/// list to read, not a verdict, because a harmless synonym is in it too.
List<String> _addedWords(String checked, String wording) {
  String stem(String w) => w.length > 5 ? w.substring(0, 5) : w;
  final word = RegExp(r'[a-z]{4,}');
  final known = {
    for (final m in word.allMatches(checked.toLowerCase())) stem(m[0]!),
  };
  return {
    for (final m in word.allMatches(wording.toLowerCase()))
      if (!known.contains(stem(m[0]!)) && !_plain.contains(m[0])) m[0]!,
  }.toList();
}

const _plain = {
  'that', 'this', 'these', 'those', 'with', 'from', 'your', 'have', 'been',
  'will', 'would', 'should', 'which', 'when', 'what', 'they', 'their', 'them',
  'there', 'here', 'also', 'into', 'than', 'then', 'such', 'some', 'very', //
  'about', 'based', 'between', 'around', 'over', 'under', 'only', 'more',
  'please', 'information', 'according', 'however', 'while', 'were', 'does',
};

Map<String, Object?> _summary(String mode, List<Map<String, Object?>> rows) {
  int count(bool Function(Map<String, Object?>) test) =>
      rows.where(test).length;
  final times = [
    for (final r in rows)
      (r['calls'] as List).fold<int>(
        0,
        (a, c) => a + ((c as Map)['ms'] as int),
      ),
  ]..sort();
  final reasons = <String, int>{};
  for (final r in rows) {
    if (r['reason'] case final String reason) {
      reasons[reason] = (reasons[reason] ?? 0) + 1;
    }
  }
  return {
    'mode': mode,
    'cases': rows.length,
    'kept': count((r) => r['kept'] == true),
    // Kept, and at least one word in ten differs: more than a copy.
    'keptAndReworded': count(
      (r) => r['kept'] == true && ((r['changed'] as double?) ?? 0) >= 0.1,
    ),
    'refusedTurns': count((r) => r['delivered'] == null),
    'reasons': reasons,
    'exactCopies': count((r) => r['exactCopy'] == true),
    'withLostContent': count((r) => r['loses'] == true),
    'judgeAbstained': count(
      (r) => r['delivered'] == null && r['reason'] == null,
    ),
    'withAddedNumbers': count(
      (r) => ((r['addedNumbers'] as List?) ?? []).isNotEmpty,
    ),
    'withAddedWords': count(
      (r) => ((r['addedWords'] as List?) ?? []).isNotEmpty,
    ),
    'medianMs': times[times.length ~/ 2],
    'maxMs': times.last,
  };
}

class _Recorder implements SlmInference {
  _Recorder(this.inner);

  final SlmInference inner;

  /// Replaces the shipped synthesis instructions, when set.
  String? synthesisPrompt;
  final calls = <Map<String, Object?>>[];

  Future<String> ask(String prompt, String checked, int limit) async {
    synthesisPrompt = prompt;
    final result = await infer(
      SlmRequest(
        role: SlmRole.synthesizer,
        instructions: '',
        input: _input(checked),
        maxOutputTokens: limit,
      ),
    );
    return result is SlmSuccess ? result.output.trim() : '';
  }

  static String _input(String checked) =>
      jsonEncode({'locale': 'en-LK', 'checkedFindings': checked});

  /// A prompt file may end with worked examples: `=== INPUT`, `=== OUTPUT`.
  SlmRequest _withPrompt(SlmRequest request, String prompt) {
    final [instructions, ...blocks] = prompt.split('\n=== INPUT\n');
    return SlmRequest(
      role: request.role,
      instructions: instructions.trim(),
      examples: [
        for (final block in blocks)
          if (block.split('\n=== OUTPUT\n') case [final given, final wanted])
            SlmExample(input: _input(given), output: wanted.trim()),
      ],
      input: request.input,
      maxOutputTokens: request.maxOutputTokens,
      timeout: request.timeout,
    );
  }

  @override
  Future<SlmResult> infer(SlmRequest asked) async {
    final prompt = synthesisPrompt;
    final request = asked.role == SlmRole.synthesizer && prompt != null
        ? _withPrompt(asked, prompt)
        : asked;
    final result = await inner.infer(request);
    calls.add({
      'role': request.role.name,
      'output': result is SlmSuccess ? result.output : null,
      'ms': result.metrics.elapsed.inMilliseconds,
      'outputTokens': result.metrics.outputTokens,
    });
    return result;
  }
}

/// Stands for the evidence gate: the examples are already checked text.
class _Gate implements WorkflowFinalizer {
  const _Gate(this.text);

  final String text;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async =>
      FinalizationProposal(decision: JudgeDecision.pass, finalText: text);
}

WorkflowSnapshot _snapshot(int tasks) => WorkflowSnapshot(
  turnId: 'eval',
  revision: 1,
  sequence: 1,
  tasks: [
    for (var i = 0; i < tasks; i++)
      TaskRecordSnapshot(
        taskId: 't$i',
        state: TaskState.succeeded,
        dependencies: const [],
        consumedInputs: const [],
        attemptCount: 1,
      ),
  ],
  acceptedResults: const {},
);
