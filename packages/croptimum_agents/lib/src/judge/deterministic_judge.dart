import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'issue.dart';
import 'judge_input.dart';
import 'rules/coverage_rules.dart';
import 'rules/dose_rules.dart';
import 'rules/freshness_rules.dart';
import 'rules/grounding_rules.dart';
import 'rules/shape_rules.dart';
import 'verdict.dart';

/// Names the set of rules, recorded in every verdict.
const judgeRulesetVersion = 'judge-2';

/// The rules in the order they run within their stage.
const defaultJudgeRules = <JudgeRule>[
  ClaimSpansRule(),
  DraftSizeRule(),
  DraftLanguageRule(),
  CitationsResolveRule(),
  ClaimTasksRule(),
  BoundValuesRule(),
  ValueEvidenceRule(),
  ExactDoseRule(),
  ShownFreshnessRule(),
  ShownIssueTimeRule(),
  CaveatRule(),
  AdviceAgeRule(),
  ExpiredForecastRule(),
  EvidenceCoversDayRule(),
  MissingTaskRule(),
  SettledGapRule(),
  PartialGapRule(),
  AcceptedTaskRule(),
  SupportedFindingRule(),
  TurnNoteRule(),
];

/// Checks a draft with fixed rules and returns `PASS`, `REVISE` or `ABSTAIN`.
///
/// It reads and decides; it never launches work or changes workflow state.
/// The executor acts on the verdict and counts how many revisions are allowed.
class DeterministicJudge {
  const DeterministicJudge({
    this.rules = defaultJudgeRules,
    this.reviewStages = const [],
  });

  final List<JudgeRule> rules;

  /// Optional reviewers, such as a language model. They run only when every
  /// rule passed and can only make the verdict stricter.
  final List<ReviewStage> reviewStages;

  Verdict evaluate(JudgeInput input) {
    final issues = <Issue>[];
    for (final stage in JudgeStage.values) {
      for (final rule in rules.where((rule) => rule.stage == stage)) {
        issues.addAll(
          rule.check(input, issuesSoFar: List.unmodifiable(issues)),
        );
      }
      // Later rules cannot trust a draft whose structure is broken.
      if (stage == JudgeStage.shape && issues.isNotEmpty) break;
    }
    if (issues.isEmpty) {
      for (final reviewer in reviewStages) {
        final found = reviewer.review(input);
        for (final issue in found) {
          if (issue.action != IssueAction.redraft &&
              issue.action != IssueAction.stop) {
            throw ArgumentError(
              'A reviewer may only ask to redraft or stop, not '
              '${issue.action.name}.',
            );
          }
        }
        issues.addAll(found);
      }
    }
    return _decide(issues, input.snapshot);
  }

  Verdict _decide(List<Issue> issues, WorkflowSnapshot snapshot) {
    if (issues.isEmpty) {
      return Verdict(
        decision: JudgeDecision.pass,
        rulesetVersion: judgeRulesetVersion,
      );
    }
    final known = {for (final record in snapshot.tasks) record.taskId};
    final invalid = issues.where((issue) => !_valid(issue, known)).toList();
    if (invalid.isNotEmpty) {
      return Verdict(
        decision: JudgeDecision.abstain,
        rulesetVersion: judgeRulesetVersion,
        issues: [
          ...issues,
          Issue(
            ruleId: 'JDG-01',
            code: IssueCode.format,
            target: const IssueTarget.synth(),
            action: IssueAction.stop,
          ),
        ],
      );
    }
    final blocked = issues.any(
      (issue) =>
          issue.action == IssueAction.stop || issue.code == IssueCode.policy,
    );
    final fixable = issues.any(
      (issue) =>
          issue.action == IssueAction.refresh ||
          issue.action == IssueAction.rerun ||
          issue.action == IssueAction.redraft,
    );
    return Verdict(
      decision: !blocked && fixable
          ? JudgeDecision.revise
          : JudgeDecision.abstain,
      rulesetVersion: judgeRulesetVersion,
      issues: issues,
    );
  }

  /// An issue's action must suit its target.
  bool _valid(Issue issue, Set<String> knownTasks) => switch (issue.action) {
    IssueAction.refresh || IssueAction.rerun =>
      issue.target.kind == IssueTargetKind.task &&
          knownTasks.contains(issue.target.id),
    IssueAction.redraft => issue.target.kind == IssueTargetKind.synth,
    IssueAction.ask => issue.target.kind == IssueTargetKind.input,
    IssueAction.stop => true,
  };
}
