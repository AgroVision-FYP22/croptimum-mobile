import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter/foundation.dart';

import '../app/assistant_turn.dart';

/// Research events are printed only in non-release builds started with
/// `--dart-define=CROPTIMUM_RESEARCH=true`. The campaign runner reads them from
/// logcat as `CroptimumResearch {json}` lines.
const researchEventsEnabled =
    !kReleaseMode && bool.fromEnvironment('CROPTIMUM_RESEARCH');

void logResearchEvent(Map<String, Object?> event) {
  if (researchEventsEnabled) {
    debugPrint('CroptimumResearch ${jsonEncode(event)}');
  }
}

/// Debug/research wrapper that records which Small Language Model roles were
/// actually invoked, and whether each call succeeded. It stores no prompts,
/// no model output and no findings. It adds no model, controller or monitor:
/// it only observes the single shared [SlmInference] it wraps.
final class RecordingSlmInference implements SlmInference {
  RecordingSlmInference(this._inner);

  final SlmInference _inner;
  final calls =
      <({SlmRole role, bool success, String? failure, int elapsedUs})>[];

  List<SlmRole> get roles => [for (final call in calls) call.role];

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    final timer = Stopwatch()..start();
    final result = await _inner.infer(request);
    calls.add((
      role: request.role,
      success: result is SlmSuccess,
      failure: result is SlmFailure ? result.reason.name : null,
      elapsedUs: timer.elapsedMicroseconds,
    ));
    return result;
  }
}

/// Roles a complete local workflow is expected to run.
const fullLocalWorkflowRoles = [
  SlmRole.planner,
  SlmRole.synthesizer,
  SlmRole.judge,
];

/// The `turnOutcome` research event: what the workflow actually did.
///
/// Nothing here is assumed. A role that did not run is listed as not run, a
/// keyword plan is reported as a planner fallback, and a Judge decision is
/// reported only when the Judge ran (and is then marked as derived from the
/// terminal status, because the executor does not expose the raw decision).
Map<String, Object?> buildTurnOutcome({
  required AssistantAnswer answer,
  required RecordingSlmInference recorder,
  required Duration elapsed,
  List<SlmRole> rolesExpected = fullLocalWorkflowRoles,
  Duration? deadline,
}) {
  final ran = recorder.roles.toSet();
  final judgeRan = ran.contains(SlmRole.judge);
  final plannerRan = ran.contains(SlmRole.planner);
  final missing = [
    for (final role in rolesExpected)
      if (!ran.contains(role)) role.name,
  ];
  final failedCalls = [
    for (final call in recorder.calls)
      if (!call.success) '${call.role.name}:${call.failure}',
  ];
  final taskFailures = [
    for (final task in answer.tasks)
      if (task.state != TaskState.succeeded)
        '${task.operation}:${task.state.name}',
  ];
  String? judgeDecision;
  if (judgeRan) {
    judgeDecision = switch (answer.status) {
      AssistantStatus.answered => 'PASS',
      AssistantStatus.abstained => 'ABSTAIN',
      _ => null,
    };
  }
  return {
    'event': 'turnOutcome',
    'kind': 'turnOutcome',
    'terminal': switch (answer.status) {
      AssistantStatus.answered => 'answer',
      AssistantStatus.abstained => 'abstention',
      final other => other.name,
    },
    'status': answer.status.name,
    'elapsedUs': elapsed.inMicroseconds,
    // A model plan that validated runs as a language-model plan; a keyword
    // plan means the Planner was absent, failed or was rejected.
    'planValid': plannerRan
        ? answer.planSource == PlanSource.languageModel
        : null,
    'plannerFallback': plannerRan && answer.planSource == PlanSource.keywords,
    'planSource': answer.planSource?.name,
    'rolesExpected': [for (final role in rolesExpected) role.name],
    'rolesRan': recorder.roles.map((role) => role.name).toList(),
    'rolesNotRun': missing,
    'gateSkips': [
      for (final role in missing)
        if (role != SlmRole.planner.name) role,
    ],
    'judgeDecision': judgeDecision,
    'judgeDecisionSource': judgeDecision == null
        ? null
        : 'derived_from_terminal_status',
    'abstained': answer.status == AssistantStatus.abstained,
    'failures': [...failedCalls, ...taskFailures],
    'evidenceGaps': [
      for (final task in answer.tasks)
        if (task.state != TaskState.succeeded) task.operation,
    ],
    'deadlineOutcome': answer.status == AssistantStatus.timedOut
        ? 'expired'
        : (deadline != null && elapsed > deadline ? 'exceeded' : 'met'),
    // Quality is scored separately against independently reviewed
    // expectations; the harness never marks a run correct by itself.
    'quality': null,
  };
}
