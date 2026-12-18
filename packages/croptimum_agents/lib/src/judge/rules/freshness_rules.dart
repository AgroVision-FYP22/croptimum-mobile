import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../../synthesis/draft.dart';
import '../issue.dart';
import '../judge_input.dart';

Issue _redraft(String ruleId, IssueCode code, Iterable<String> claimIds) =>
    Issue(
      ruleId: ruleId,
      code: code,
      target: const IssueTarget.synth(),
      action: IssueAction.redraft,
      claimIds: claimIds.toSet().toList(),
    );

/// FRS-01: the freshness the text tells the reader equals the freshness the
/// evidence has now. Expired evidence is handled by FRS-05.
class ShownFreshnessRule implements JudgeRule {
  const ShownFreshnessRule();

  @override
  String get id => 'FRS-01';

  @override
  JudgeStage get stage => JudgeStage.freshness;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      for (final citation in claim.citations) {
        final evidence = input.evidenceFor(claim, citation);
        if (evidence == null) continue;
        final actual = input.policy.assess(evidence, now: input.now);
        if (actual != EvidenceFreshness.expired && citation.shownAs != actual) {
          bad.add(claim.id);
        }
      }
    }
    return bad.isEmpty ? const [] : [_redraft(id, IssueCode.stale, bad)];
  }
}

/// FRS-02: the issue time the text states is the evidence's own, or none when
/// the text says the time is unknown.
class ShownIssueTimeRule implements JudgeRule {
  const ShownIssueTimeRule();

  @override
  String get id => 'FRS-02';

  @override
  JudgeStage get stage => JudgeStage.freshness;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      for (final citation in claim.citations) {
        final evidence = input.evidenceFor(claim, citation);
        if (evidence == null) continue;
        final expected = citation.shownAs == EvidenceFreshness.unknown
            ? null
            : evidence.issuedAt;
        if (citation.shownIssuedAt != expected) bad.add(claim.id);
      }
    }
    return bad.isEmpty ? const [] : [_redraft(id, IssueCode.ungrounded, bad)];
  }
}

/// FRS-03: every source the answer relies on has a caveat that states its age.
class CaveatRule implements JudgeRule {
  const CaveatRule();

  @override
  String get id => 'FRS-03';

  @override
  JudgeStage get stage => JudgeStage.freshness;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    String key(String task, Citation c) =>
        '$task|${c.evidenceId}@${c.evidenceVersion}';
    final caveated = {
      for (final claim in input.draft.claims)
        if (claim.kind == ClaimKind.caveat)
          for (final task in claim.taskIds)
            for (final citation in claim.citations) key(task, citation),
    };
    final bad = <String>[];
    for (final claim in input.draft.claims) {
      if (claim.kind != ClaimKind.fact && claim.kind != ClaimKind.advice) {
        continue;
      }
      for (final task in claim.taskIds) {
        for (final citation in claim.citations) {
          if (!caveated.contains(key(task, citation))) bad.add(claim.id);
        }
      }
    }
    return bad.isEmpty ? const [] : [_redraft(id, IssueCode.missing, bad)];
  }
}

/// FRS-04: advice to act rests only on evidence recent enough for action.
class AdviceAgeRule implements JudgeRule {
  const AdviceAgeRule();

  @override
  String get id => 'FRS-04';

  @override
  JudgeStage get stage => JudgeStage.freshness;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final issues = <Issue>[];
    for (final claim in input.draft.claims) {
      if (claim.kind != ClaimKind.advice) continue;
      for (final citation in claim.citations) {
        final evidence = input.evidenceFor(claim, citation);
        if (evidence == null ||
            input.policy.supportsAdvice(evidence, now: input.now)) {
          continue;
        }
        issues.add(
          claim.taskIds.isEmpty
              ? Issue(
                  ruleId: id,
                  code: IssueCode.stale,
                  target: const IssueTarget.synth(),
                  action: IssueAction.stop,
                  claimIds: [claim.id],
                )
              : Issue(
                  ruleId: id,
                  code: IssueCode.stale,
                  target: IssueTarget.task(claim.taskIds.first),
                  action: IssueAction.refresh,
                  claimIds: [claim.id],
                ),
        );
      }
    }
    return issues;
  }
}

/// FRS-05: a forecast that has expired by now is fetched again instead of
/// being reported as expired.
class ExpiredForecastRule implements JudgeRule {
  const ExpiredForecastRule();

  @override
  String get id => 'FRS-05';

  @override
  JudgeStage get stage => JudgeStage.freshness;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) => [
    for (final record in input.snapshot.tasks)
      if (input
              .accepted(record.taskId)
              ?.evidence
              .any(
                (e) =>
                    e.kind == EvidenceKind.forecast &&
                    input.policy.assess(e, now: input.now) ==
                        EvidenceFreshness.expired,
              ) ??
          false)
        Issue(
          ruleId: id,
          code: IssueCode.stale,
          target: IssueTarget.task(record.taskId),
          action: IssueAction.refresh,
        ),
  ];
}

/// APP-01: the forecast evidence covers the whole day the forecast is for, in
/// the location's own calendar.
class EvidenceCoversDayRule implements JudgeRule {
  const EvidenceCoversDayRule();

  @override
  String get id => 'APP-01';

  @override
  JudgeStage get stage => JudgeStage.applicability;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final issues = <Issue>[];
    for (final record in input.snapshot.tasks) {
      final result = input.accepted(record.taskId);
      final payload = result?.payload?.value;
      final window = payload == null
          ? null
          : input.config.viewOf(payload)?.window(payload);
      if (result == null || window == null) continue;
      for (final evidence in result.evidence) {
        if (evidence.kind != EvidenceKind.forecast) continue;
        final from = evidence.validFrom;
        final until = evidence.validUntil;
        if (from == null ||
            until == null ||
            from.isAfter(window.start) ||
            until.isBefore(window.end)) {
          issues.add(
            Issue(
              ruleId: id,
              code: IssueCode.stale,
              target: IssueTarget.task(record.taskId),
              action: IssueAction.rerun,
            ),
          );
        }
      }
    }
    return issues;
  }
}
