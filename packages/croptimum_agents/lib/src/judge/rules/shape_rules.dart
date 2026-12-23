import 'dart:math';

import '../issue.dart';
import '../judge_input.dart';

Issue _redraft(String ruleId, Iterable<String> claimIds) => Issue(
  ruleId: ruleId,
  code: IssueCode.format,
  target: const IssueTarget.synth(),
  action: IssueAction.redraft,
  claimIds: claimIds.toSet().toList(),
);

/// SHP-01: every claim sits inside the text, in order, without overlap, and
/// does not cut a character in half.
class ClaimSpansRule implements JudgeRule {
  const ClaimSpansRule();

  @override
  String get id => 'SHP-01';

  @override
  JudgeStage get stage => JudgeStage.shape;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final text = input.draft.text;
    final bad = <String>[];
    var previousEnd = 0;
    for (final claim in input.draft.claims) {
      final inside =
          claim.start >= previousEnd &&
          claim.end > claim.start &&
          claim.end <= text.length;
      if (inside && !_splits(text, claim.start) && !_splits(text, claim.end)) {
        previousEnd = claim.end;
      } else {
        bad.add(claim.id);
      }
    }
    return bad.isEmpty ? const [] : [_redraft(id, bad)];
  }

  /// True when [offset] falls between the two halves of a surrogate pair.
  bool _splits(String text, int offset) =>
      offset > 0 &&
      offset < text.length &&
      (text.codeUnitAt(offset) & 0xfc00) == 0xdc00;
}

/// SHP-02: the draft is not empty and within the size limits, which grow with
/// the number of tasks, and claim IDs are unique.
class DraftSizeRule implements JudgeRule {
  const DraftSizeRule();

  @override
  String get id => 'SHP-02';

  @override
  JudgeStage get stage => JudgeStage.shape;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final draft = input.draft;
    final room = max(1, input.snapshot.tasks.length);
    final ids = draft.claims.map((claim) => claim.id).toList();
    final problem =
        draft.text.trim().isEmpty ||
        draft.text.length > input.config.maxLength * room ||
        draft.claims.length > input.config.maxClaims * room ||
        ids.toSet().length != ids.length;
    return problem ? [_redraft(id, const [])] : const [];
  }
}

/// SHP-03: the answer is in the language that was asked for, or in English
/// with the fallback recorded.
class DraftLanguageRule implements JudgeRule {
  const DraftLanguageRule();

  @override
  String get id => 'SHP-03';

  @override
  JudgeStage get stage => JudgeStage.shape;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final draft = input.draft;
    final wrong =
        draft.language != input.language ||
        (draft.languageFallback && draft.language != 'en');
    return wrong ? [_redraft(id, const [])] : const [];
  }
}
