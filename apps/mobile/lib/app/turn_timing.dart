import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter/foundation.dart';

const traceTurnTiming =
    !kReleaseMode && bool.fromEnvironment('CROPTIMUM_TRACE_TIMINGS');

void logTurnTiming(String phase, Map<String, Object?> values) {
  if (traceTurnTiming) {
    debugPrint('CroptimumTiming ${jsonEncode({'phase': phase, ...values})}');
  }
}

void logPlannerTiming(SlmMetrics metrics) {
  logTurnTiming('plannerInference', {
    'elapsedUs': metrics.elapsed.inMicroseconds,
    'queueUs': metrics.queue.inMicroseconds,
    'loadUs': metrics.modelLoad?.inMicroseconds,
    'prefillUs': metrics.prefill?.inMicroseconds,
    'generationUs': metrics.decode?.inMicroseconds,
    'firstTokenUsAfterPrefillStart': metrics.timeToFirstToken?.inMicroseconds,
    'promptTokens': metrics.promptTokens,
    'outputTokens': metrics.outputTokens,
    'checkpointPath': metrics.checkpointPath,
    'checkpointUs': metrics.checkpointTime?.inMicroseconds,
    'reusedPromptTokens': metrics.reusedPromptTokens,
  });
}

final class TimedTaskRunner implements TaskRunner {
  const TimedTaskRunner(this.runner);

  final TaskRunner runner;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final timer = Stopwatch()..start();
    TaskOutcome? outcome;
    try {
      return outcome = await runner.run(request);
    } finally {
      logTurnTiming('task', {
        'operation': request.correlation.operationId.value,
        'status': outcome?.status.name,
        'elapsedUs': timer.elapsedMicroseconds,
      });
    }
  }
}
