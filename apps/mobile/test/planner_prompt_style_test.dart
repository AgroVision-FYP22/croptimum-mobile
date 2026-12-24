import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the long Planner prompt is off, and never used with planner v1', () {
    WholePlanPromptStyle style(bool long, bool downloads) =>
        resolvePlannerPromptStyle(long: long, downloadsAdapter: downloads);

    expect(style(false, true), WholePlanPromptStyle.short);
    expect(style(false, false), WholePlanPromptStyle.short);
    expect(style(true, false), WholePlanPromptStyle.long);
    expect(() => style(true, true), throwsStateError);
  });
}
