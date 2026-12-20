import '../../synthesis/draft.dart';
import '../issue.dart';
import '../judge_input.dart';

Issue _ungrounded(String ruleId, Iterable<String> claimIds) => Issue(
  ruleId: ruleId,
  code: IssueCode.ungrounded,
  target: const IssueTarget.synth(),
  action: IssueAction.redraft,
  claimIds: claimIds.toSet().toList(),
);

List<Issue> _issues(String id, List<String> bad) =>
    bad.isEmpty ? const [] : [_ungrounded(id, bad)];

bool _states(DraftClaim claim) =>
    claim.kind == ClaimKind.fact || claim.kind == ClaimKind.advice;

/// GRD-01: a statement of fact or advice cites evidence, and every citation
/// points to evidence that exists in an accepted result of the claim's tasks.
class CitationsResolveRule implements JudgeRule {
  const CitationsResolveRule();

  @override
  String get id => 'GRD-01';

  @override
  JudgeStage get stage => JudgeStage.grounding;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      if (_states(claim) && claim.citations.isEmpty) bad.add(claim.id);
      for (final citation in claim.citations) {
        if (input.evidenceFor(claim, citation) == null) bad.add(claim.id);
      }
    }
    return _issues(id, bad);
  }
}

/// GRD-02: a claim that states something relies only on tasks that produced
/// an accepted result.
class ClaimTasksRule implements JudgeRule {
  const ClaimTasksRule();

  @override
  String get id => 'GRD-02';

  @override
  JudgeStage get stage => JudgeStage.grounding;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      if (claim.kind == ClaimKind.limitation) continue;
      if (claim.taskIds.isEmpty ||
          claim.taskIds.any((task) => input.accepted(task) == null)) {
        bad.add(claim.id);
      }
    }
    return _issues(id, bad);
  }
}

/// GRD-03: every number equals the source value exactly, in the right unit.
/// A number for a field the producer did not report is wrong, not zero.
class BoundValuesRule implements JudgeRule {
  const BoundValuesRule();

  @override
  String get id => 'GRD-03';

  @override
  JudgeStage get stage => JudgeStage.grounding;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      for (final value in claim.values) {
        final payload = input.accepted(value.taskId)?.payload?.value;
        final view = payload == null ? null : input.config.viewOf(payload);
        final actual = view?.field(payload!, value.field);
        if (view == null ||
            actual == null ||
            actual != value.value ||
            view.unit(value.field) != value.unit) {
          bad.add(claim.id);
        }
      }
    }
    return _issues(id, bad);
  }
}

/// GRD-04: a number's evidence is one of the claim's citations, and its task is
/// one of the claim's tasks.
class ValueEvidenceRule implements JudgeRule {
  const ValueEvidenceRule();

  @override
  String get id => 'GRD-04';

  @override
  JudgeStage get stage => JudgeStage.grounding;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      for (final value in claim.values) {
        final cited = claim.citations.any(
          (c) =>
              c.evidenceId == value.evidenceId &&
              c.evidenceVersion == value.evidenceVersion,
        );
        if (!cited || !claim.taskIds.contains(value.taskId)) bad.add(claim.id);
      }
    }
    return _issues(id, bad);
  }
}
