import '../../findings/select_findings.dart';
import '../../safety/dose_lines.dart';
import '../../safety/restricted_pesticides.dart';
import '../issue.dart';
import '../judge_input.dart';

/// DOS-01: every product line of a result is in the answer word for word, and
/// the answer then names no banned or restricted pesticide.
class ExactDoseRule implements JudgeRule {
  const ExactDoseRule();

  @override
  String get id => 'DOS-01';

  @override
  JudgeStage get stage => JudgeStage.grounding;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) {
    final lines = [
      for (final record in input.snapshot.tasks)
        if (input.accepted(record.taskId) case final result?)
          ...doseLinesOfResult(
            result,
            holdDoses: holdsDoses(input.snapshot, record.taskId),
          ),
    ];
    if (lines.isEmpty) return const [];
    final text = input.draft.text;
    if (lines.every(text.contains) && !namesRestrictedPesticide(text)) {
      return const [];
    }
    return [
      Issue(
        ruleId: id,
        code: IssueCode.policy,
        target: const IssueTarget.synth(),
        action: IssueAction.stop,
      ),
    ];
  }
}
