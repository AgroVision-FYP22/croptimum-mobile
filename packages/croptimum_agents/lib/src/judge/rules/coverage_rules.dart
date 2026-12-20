import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../../synthesis/draft.dart';
import '../issue.dart';
import '../judge_input.dart';

Issue _missing(String ruleId, Iterable<String> tasks) => Issue(
  ruleId: ruleId,
  code: IssueCode.missing,
  target: const IssueTarget.synth(),
  action: IssueAction.redraft,
  claimIds: tasks.toList(),
);

bool _mentions(JudgeInput input, String taskId, {ClaimKind? kind}) =>
    input.draft.claims.any(
      (claim) =>
          claim.taskIds.contains(taskId) &&
          (kind == null || claim.kind == kind),
    );

/// COV-01: a task that produced no accepted result is named in the answer as
/// a limitation, so nothing is silently dropped.
class MissingTaskRule implements JudgeRule {
  const MissingTaskRule();

  @override
  String get id => 'COV-01';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final missing = [
      for (final record in input.snapshot.tasks)
        if (input.accepted(record.taskId) == null &&
            !_mentions(input, record.taskId, kind: ClaimKind.limitation))
          record.taskId,
    ];
    return missing.isEmpty ? const [] : [_missing(id, missing)];
  }
}

/// COV-02: every settled gap reported by the dependency engine is stated.
class SettledGapRule implements JudgeRule {
  const SettledGapRule();

  @override
  String get id => 'COV-02';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final missing = [
      for (final SettledGap(:taskId) in input.gaps)
        if (!_mentions(input, taskId, kind: ClaimKind.limitation)) taskId,
    ];
    return missing.isEmpty ? const [] : [_missing(id, missing)];
  }
}

/// COV-03: when a result says it is partial, the answer says what is missing.
class PartialGapRule implements JudgeRule {
  const PartialGapRule();

  @override
  String get id => 'COV-03';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final missing = [
      for (final record in input.snapshot.tasks)
        if ((input.accepted(record.taskId)?.gaps.isNotEmpty ?? false) &&
            !_mentions(input, record.taskId, kind: ClaimKind.limitation))
          record.taskId,
    ];
    return missing.isEmpty ? const [] : [_missing(id, missing)];
  }
}

/// COV-04: a task with an accepted result appears in the answer.
class AcceptedTaskRule implements JudgeRule {
  const AcceptedTaskRule();

  @override
  String get id => 'COV-04';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final missing = [
      for (final record in input.snapshot.tasks)
        if (input.accepted(record.taskId) != null &&
            !_mentions(input, record.taskId))
          record.taskId,
    ];
    return missing.isEmpty ? const [] : [_missing(id, missing)];
  }
}

/// COV-06: each note about how a turn input was obtained is stated, such as
/// a place taken from a town name rather than a measured position.
class TurnNoteRule implements JudgeRule {
  const TurnNoteRule();

  @override
  String get id => 'COV-06';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final missing = [
      for (final key in input.snapshot.currentInputVersions.keys)
        if (isTurnNoteVersionKey(key) &&
            !_mentions(input, key, kind: ClaimKind.limitation))
          key,
    ];
    return missing.isEmpty ? const [] : [_missing(id, missing)];
  }
}

/// COV-05: an answer made only of limitations is not an answer. It is refused,
/// unless a task can still be run again to fix it.
class SupportedFindingRule implements JudgeRule {
  const SupportedFindingRule();

  @override
  String get id => 'COV-05';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final fixable = issuesSoFar.any(
      (issue) =>
          issue.target.kind == IssueTargetKind.task &&
          (issue.action == IssueAction.refresh ||
              issue.action == IssueAction.rerun),
    );
    final supported = input.draft.claims.any(
      (claim) => claim.kind == ClaimKind.fact || claim.kind == ClaimKind.advice,
    );
    if (fixable || supported) return const [];
    return [
      Issue(
        ruleId: id,
        code: IssueCode.missing,
        target: const IssueTarget.synth(),
        action: IssueAction.stop,
      ),
    ];
  }
}
