import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/local_models.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the pinned Planner adapter always gets the long prompt', () {
    WholePlanPromptStyle style(bool long, bool pinned) =>
        resolvePlannerPromptStyle(long: long, pinnedAdapter: pinned);

    expect(style(false, true), WholePlanPromptStyle.long);
    expect(style(true, true), WholePlanPromptStyle.long);
    expect(style(true, false), WholePlanPromptStyle.long);
    expect(style(false, false), WholePlanPromptStyle.short);
  });

  test('a normal build uses three pinned adapters that can be downloaded', () {
    for (final file in pinnedAdapters.values) {
      expect(file.url, isNotNull, reason: file.name);
    }
    expect(pinnedAdapters, {
      SlmRole.planner: plannerAdapter,
      SlmRole.synthesizer: answeringSynthesizerAdapter,
      SlmRole.judge: answeringJudgeAdapter,
    });
  });
}
