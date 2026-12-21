import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../app/assistant_turn.dart';

/// One model call as the assistant made it. Only synthetic inputs are used by
/// the Milestone A fixture, so the output text may be recorded.
final class RoleCall {
  RoleCall({
    required this.role,
    required this.request,
    required this.startedAt,
    required this.elapsed,
    required this.success,
    this.output,
    this.failure,
    this.cachePath,
    this.reusedPromptTokens,
    this.promptTokens,
    this.hasFixedPrefix = false,
  });

  final SlmRole role;
  final SlmRequest request;
  final Duration startedAt;
  final Duration elapsed;
  final bool success;
  final String? output;
  final SlmFailureReason? failure;

  /// Backend checkpoint outcome: created, restored, resident, fallback ...
  final String? cachePath;
  final int? reusedPromptTokens;
  final int? promptTokens;
  final bool hasFixedPrefix;

  /// A hit is a call that reused stored state. A checkpoint that was only
  /// created, or a compatibility failure, never counts.
  bool get hit =>
      (cachePath == 'restored' || cachePath == 'resident') &&
      (reusedPromptTokens ?? 0) > 0;

  Map<String, Object?> toJson() => {
    'role': role.name,
    'startedMs': startedAt.inMilliseconds,
    'elapsedMs': elapsed.inMilliseconds,
    'success': success,
    if (failure != null) 'failure': failure!.name,
    'cachePath': cachePath,
    'reusedPromptTokens': reusedPromptTokens,
    'promptTokens': promptTokens,
    'fixedPrefixEligible': hasFixedPrefix,
    'hit': hit,
    'output': output,
  };
}

/// Wraps the real inference entry point and records every call, in order.
/// The wrapper changes nothing about a request or its result.
final class TracingInference implements SlmInference {
  TracingInference(this._inner, {Stopwatch? clock})
    : _clock = clock ?? (Stopwatch()..start());

  final SlmInference _inner;
  final Stopwatch _clock;
  final List<RoleCall> calls = [];

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    final started = _clock.elapsed;
    SlmResult result;
    try {
      result = await _inner.infer(request);
    } catch (_) {
      calls.add(
        RoleCall(
          role: request.role,
          request: request,
          startedAt: started,
          elapsed: _clock.elapsed - started,
          success: false,
          failure: SlmFailureReason.runtimeFailure,
          hasFixedPrefix: request.fixedInstructionPrefix != null,
        ),
      );
      rethrow;
    }
    calls.add(
      RoleCall(
        role: request.role,
        request: request,
        startedAt: started,
        elapsed: _clock.elapsed - started,
        success: result is SlmSuccess,
        output: result is SlmSuccess ? result.output : null,
        failure: result is SlmFailure ? result.reason : null,
        cachePath: result.metrics.checkpointPath,
        reusedPromptTokens: result.metrics.reusedPromptTokens,
        promptTokens: result.metrics.promptTokens,
        hasFixedPrefix: request.fixedInstructionPrefix != null,
      ),
    );
    return result;
  }
}

/// The final outcome of a real turn, reduced to what the report needs.
enum RecordedOutcome { answer, abstain, timeout, fallback, other }

/// What happened in one turn: planning source, which roles actually ran, the
/// evidence gate and the final outcome.
final class TurnRecord {
  TurnRecord({
    required this.label,
    required this.answer,
    required this.calls,
    required this.elapsed,
  });

  final String label;
  final AssistantAnswer answer;
  final List<RoleCall> calls;
  final Duration elapsed;

  bool get planningFellBackToKeywords =>
      answer.planSource == PlanSource.keywords;

  bool ran(SlmRole role) => calls.any((c) => c.role == role);

  /// The deterministic gate runs before the Synthesizer. The Synthesizer is
  /// only called when the gate passed, so its absence means the gate did not
  /// pass, or the turn ended before finalization.
  bool get evidenceGatePassed => ran(SlmRole.synthesizer);

  /// Whether the turn reached all three model roles.
  bool get reachedAllRoles => SlmRole.values.every(ran);

  /// A turn that ended in a successful Judge PASS is an answer; a semantic
  /// abstention is recorded as an abstention, never as an answer.
  RecordedOutcome get outcome => switch (answer.status) {
    AssistantStatus.answered => RecordedOutcome.answer,
    AssistantStatus.abstained => RecordedOutcome.abstain,
    AssistantStatus.timedOut => RecordedOutcome.timeout,
    _ when planningFellBackToKeywords => RecordedOutcome.fallback,
    _ => RecordedOutcome.other,
  };

  Map<String, Object?> toJson() => {
    'label': label,
    'status': answer.status.name,
    'outcome': outcome.name,
    'planSource': answer.planSource?.name,
    'planningFellBackToKeywords': planningFellBackToKeywords,
    'evidenceGatePassed': evidenceGatePassed,
    'rolesRan': [
      for (final role in SlmRole.values)
        if (ran(role)) role.name,
    ],
    'reachedAllRoles': reachedAllRoles,
    'elapsedMs': elapsed.inMilliseconds,
    'tasks': [
      for (final task in answer.tasks)
        {'operation': task.operation, 'state': task.state.name},
    ],
    'answerText': answer.text,
    'notice': answer.notice,
    'detail': answer.detail,
    'calls': [for (final call in calls) call.toJson()],
  };
}
