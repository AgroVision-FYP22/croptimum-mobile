import 'judge_decision.dart';
import 'workflow_messages.dart';

/// A task whose result will not arrive, and why.
class SettledGap {
  const SettledGap({required this.taskId, required this.reason});

  final String taskId;
  final String reason;
}

/// Turns the settled workflow into a checked answer.
///
/// Implementations synthesize a draft, judge it, and say what the executor
/// should do next. They never change workflow state themselves.
abstract interface class WorkflowFinalizer {
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  });
}

class FinalizationProposal {
  FinalizationProposal({
    required this.decision,
    this.finalText,
    this.safeReason,
    Set<String> taskIdsToRevise = const {},
  }) : taskIdsToRevise = Set.unmodifiable(taskIdsToRevise) {
    final valid = switch (decision) {
      JudgeDecision.pass =>
        finalText != null &&
            finalText!.trim().isNotEmpty &&
            safeReason == null &&
            taskIdsToRevise.isEmpty,
      JudgeDecision.abstain =>
        safeReason != null &&
            safeReason!.trim().isNotEmpty &&
            finalText == null &&
            taskIdsToRevise.isEmpty,
      JudgeDecision.revise =>
        taskIdsToRevise.isNotEmpty && finalText == null && safeReason == null,
    };
    if (!valid) {
      throw ArgumentError(
        'Finalization fields do not match the Judge decision.',
      );
    }
  }

  final JudgeDecision decision;
  final String? finalText;
  final String? safeReason;
  final Set<String> taskIdsToRevise;
}
