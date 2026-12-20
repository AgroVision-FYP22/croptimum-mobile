import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'issue.dart';

/// The Judge's decision and the reasons for it.
class Verdict {
  /// Throws [ArgumentError] when the decision and issues disagree: a pass has
  /// no issues, and a revise or abstain says why.
  Verdict({
    required this.decision,
    required this.rulesetVersion,
    List<Issue> issues = const [],
  }) : issues = List.unmodifiable(issues) {
    final valid = switch (decision) {
      JudgeDecision.pass => issues.isEmpty,
      JudgeDecision.revise || JudgeDecision.abstain => issues.isNotEmpty,
    };
    if (!valid) {
      throw ArgumentError('The decision does not match its issues.');
    }
  }

  final JudgeDecision decision;

  /// Which set of rules produced it.
  final String rulesetVersion;
  final List<Issue> issues;

  /// The tasks the executor should run again.
  Set<String> get tasksToRevise => {
    for (final issue in issues)
      if (issue.target.kind == IssueTargetKind.task &&
          (issue.action == IssueAction.refresh ||
              issue.action == IssueAction.rerun))
        issue.target.id!,
  };

  /// True when only rewriting the answer, not rerunning a task, can help.
  bool get redraftOnly =>
      decision == JudgeDecision.revise && tasksToRevise.isEmpty;

  @override
  String toString() => 'Verdict(${decision.name}, ${issues.length} issues)';
}
