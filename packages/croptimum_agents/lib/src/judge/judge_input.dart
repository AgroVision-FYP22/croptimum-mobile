import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../synthesis/constants.dart';
import '../synthesis/draft.dart';
import 'issue.dart';
import 'payload_view.dart';

enum JudgeStage { shape, grounding, freshness, applicability, coverage }

class JudgeConfig {
  const JudgeConfig({
    this.maxLength = maxDraftLength,
    this.maxClaims = maxDraftClaims,
    this.payloadViews = const [WeatherPayloadView()],
  });

  /// Limits for each task in the plan, as the Synthesizer applies them.
  final int maxLength;
  final int maxClaims;
  final List<PayloadView> payloadViews;

  PayloadView? viewOf(Object payload) {
    for (final view in payloadViews) {
      if (view.handles(payload)) return view;
    }
    return null;
  }
}

/// Everything the Judge looks at. It never changes any of it.
class JudgeInput {
  JudgeInput({
    required this.draft,
    required this.snapshot,
    required List<SettledGap> gaps,
    required this.now,
    required this.language,
    this.policy = const FreshnessPolicy(),
    this.config = const JudgeConfig(),
  }) : gaps = List.unmodifiable(gaps);

  final Draft draft;
  final WorkflowSnapshot snapshot;
  final List<SettledGap> gaps;
  final DateTime now;

  /// The language the answer should be in (`en`, `si` or `ta`).
  final String language;
  final FreshnessPolicy policy;
  final JudgeConfig config;

  /// The accepted result of [taskId], or null if the task has none.
  TaskOutcome? accepted(String taskId) {
    final result = snapshot.acceptedResults[taskId];
    if (result == null) return null;
    for (final record in snapshot.tasks) {
      if (record.taskId == taskId) {
        final ok =
            record.state == TaskState.succeeded ||
            record.state == TaskState.partial;
        return ok ? result : null;
      }
    }
    return null;
  }

  /// The evidence a citation points to, looked up in the results of the
  /// claim's own tasks. Evidence IDs repeat across tasks, so the task matters.
  EvidenceReference? evidenceFor(DraftClaim claim, Citation citation) {
    for (final taskId in claim.taskIds) {
      for (final evidence in accepted(taskId)?.evidence ?? const []) {
        if (evidence.id == citation.evidenceId &&
            evidence.version == citation.evidenceVersion) {
          return evidence;
        }
      }
    }
    return null;
  }
}

/// One check. A rule only reads its input and returns issues.
abstract interface class JudgeRule {
  /// Like `GRD-03`.
  String get id;
  JudgeStage get stage;

  /// [issuesSoFar] holds what earlier rules found, for the few rules that
  /// depend on it.
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar});
}

/// A reviewer that may add problems but never remove them.
///
/// This is where a language-model reviewer can plug in later. It runs only
/// when every deterministic rule passed, and may only ask to redraft or stop.
abstract interface class ReviewStage {
  List<Issue> review(JudgeInput input);
}
