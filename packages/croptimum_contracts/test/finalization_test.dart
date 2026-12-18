import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('FinalizationProposal', () {
    test('accepts each decision with its own fields', () {
      expect(
        FinalizationProposal(
          decision: JudgeDecision.pass,
          finalText: 'Answer',
        ).finalText,
        'Answer',
      );
      expect(
        FinalizationProposal(
          decision: JudgeDecision.abstain,
          safeReason: 'No data',
        ).safeReason,
        'No data',
      );
      expect(
        FinalizationProposal(
          decision: JudgeDecision.revise,
          taskIdsToRevise: {'t1'},
        ).taskIdsToRevise,
        {'t1'},
      );
    });

    test('rejects fields that do not match the decision', () {
      final bad = <FinalizationProposal Function()>[
        () => FinalizationProposal(decision: JudgeDecision.pass),
        () =>
            FinalizationProposal(decision: JudgeDecision.pass, finalText: ' '),
        () => FinalizationProposal(
          decision: JudgeDecision.pass,
          finalText: 'x',
          safeReason: 'y',
        ),
        () => FinalizationProposal(decision: JudgeDecision.abstain),
        () => FinalizationProposal(decision: JudgeDecision.revise),
        () => FinalizationProposal(
          decision: JudgeDecision.revise,
          finalText: 'x',
          taskIdsToRevise: {'t1'},
        ),
      ];
      for (final build in bad) {
        expect(build, throwsArgumentError);
      }
    });
  });
}
