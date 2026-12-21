import 'dart:async';
import 'dart:convert';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/widgets.dart';

import 'app/android_slm_backend.dart';

/// Development-only real-model smoke test; does not measure answer quality.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Text('SLM finalization probe'),
    ),
  );
  unawaited(_run());
}

class _Gate implements WorkflowFinalizer {
  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async => FinalizationProposal(
    decision: JudgeDecision.pass,
    finalText: 'Forecast rain for 2026-12-19: 3.2 mm. The forecast is dated.',
  );
}

class _TracingInference implements SlmInference {
  _TracingInference(this.host);
  final LocalSlmHost host;
  final roles = <String>[];
  @override
  Future<SlmResult> infer(SlmRequest request) async {
    final result = await host.infer(request);
    if (result is SlmSuccess) {
      debugPrint('FinalizationProbeOutput ${request.role.name}: ${result.output}');
    }
    roles.add(
      '${request.role.name}:${result is SlmSuccess ? 'success' : 'failure'}',
    );
    return result;
  }
}

Future<void> _run() async {
  final host = LocalSlmHost(const AndroidSlmBackend());
  host.updateActivity((chatOpen: true, turnActive: true));
  final trace = _TracingInference(host);
  try {
    final result = await SlmFinalizer(inference: trace, evidenceGate: _Gate())
        .synthesizeAndJudge(
          snapshot: WorkflowSnapshot(
            turnId: 'probe',
            revision: 1,
            sequence: 1,
            tasks: const [],
            acceptedResults: const {},
            currentInputVersions: const {},
          ),
          gaps: const [],
          locale: 'en-LK',
          deadline: DateTime.now().add(const Duration(minutes: 5)),
          cancellation: Completer<void>().future,
        );
    debugPrint(
      'FinalizationProbe ${jsonEncode({'roles': trace.roles, 'decision': result.decision.name, 'answer': result.finalText})}',
    );
  } catch (error) {
    debugPrint(
      'FinalizationProbe ${jsonEncode({'error': error.toString(), 'roles': trace.roles})}',
    );
  }
}
