import 'dart:convert';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/material.dart';

import 'app/android_slm_backend.dart';

// A separate entry point for controlled full-prefill research runs.
void main() => runApp(const MaterialApp(home: _BaselineScreen()));

class _BaselineScreen extends StatefulWidget {
  const _BaselineScreen();

  @override
  State<_BaselineScreen> createState() => _BaselineScreenState();
}

class _BaselineScreenState extends State<_BaselineScreen> {
  final _host = LocalSlmHost(const AndroidSlmBackend());
  String _status = 'Running full-prefill baseline';

  @override
  void initState() {
    super.initState();
    _host.updateActivity((chatOpen: true, turnActive: true));
    _run();
  }

  Future<void> _run() async {
    const plannerRequest = SlmRequest(
      role: SlmRole.planner,
      instructions: 'Return a JSON array starting with "p". Use ["di"] to identify disease and ["wf","tom"] for tomorrow’s forecast. Include both requested tasks.',
      input:
          'Identify the disease in my leaf photo and give tomorrow’s forecast.',
      maxOutputTokens: 64,
      outputConstraint: 'json',
      outputGrammar: '''
root ::= "[\\"p\\"," task "," task "]"
task ::= "[\\"di\\"]" | "[\\"wf\\",\\"tom\\"]" | "[\\"si\\"]"
''',
      timeout: Duration(seconds: 120),
    );
    final requests = <(String, SlmRequest)>[
      ('planner', plannerRequest),
      (
        'synthesizer',
        const SlmRequest(
          role: SlmRole.synthesizer,
          instructions: 'Summarize the supplied agricultural findings clearly and briefly.',
          input: 'Forecast: rain tomorrow. Disease finding: unavailable.',
          maxOutputTokens: 64,
          timeout: Duration(seconds: 90),
        ),
      ),
      (
        'judge',
        const SlmRequest(
          role: SlmRole.judge,
          instructions: 'Check whether the response is supported by the given evidence. Reply PASS or ABSTAIN.',
          input: 'Evidence: rain forecast tomorrow. Response: rain is expected tomorrow.',
          maxOutputTokens: 32,
          timeout: Duration(seconds: 90),
        ),
      ),
      ('planner_repeat', plannerRequest),
    ];
    for (final (name, request) in requests) {
      final result = await _host.infer(request);
      final metrics = result.metrics;
      bool? plannerCorrect;
      if (name.startsWith('planner') && result is SlmSuccess) {
        try {
          final value = jsonDecode(result.output);
          if (value is List && value.length == 3 && value.first == 'p') {
            final tasks = value.skip(1).map(jsonEncode).toSet();
            plannerCorrect =
                tasks.length == 2 &&
                tasks.contains('["di"]') &&
                tasks.contains('["wf","tom"]');
          } else {
            plannerCorrect = false;
          }
        } on FormatException {
          plannerCorrect = false;
        }
      }
      debugPrint(
        'KvBaseline ${jsonEncode({'event': 'inference', 'fixture': name, 'status': result is SlmSuccess ? 'success' : (result as SlmFailure).reason.name, 'output': result is SlmSuccess ? result.output : null, 'plannerCorrect': plannerCorrect, 'elapsedUs': metrics.elapsed.inMicroseconds, 'queueUs': metrics.queue.inMicroseconds, 'loadUs': metrics.modelLoad?.inMicroseconds, 'prefillUs': metrics.prefill?.inMicroseconds, 'generationUs': metrics.decode?.inMicroseconds, 'firstTokenUs': metrics.timeToFirstToken?.inMicroseconds, 'promptTokens': metrics.promptTokens, 'outputTokens': metrics.outputTokens})}',
      );
    }
    await _host.close();
    debugPrint('KvBaseline ${jsonEncode({'event': 'complete'})}');
    if (mounted) setState(() => _status = 'Benchmark complete');
  }

  @override
  void dispose() {
    _host.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(_status)));
}
