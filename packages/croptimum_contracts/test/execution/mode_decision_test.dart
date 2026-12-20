import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('mode_decision');
    final decision = ModeDecision(
      mode: ExecutionMode.mobile,
      needsConsent: true,
      reasonCodes: ['link_down', 'pref_infeasible', 'fallback_used'],
      capabilityWarnings: ['cached_data.weather.forecast'],
    );
    expect(wire(decision.toJson()), json);
    expect(wire(ModeDecision.fromJson(json).toJson()), json);
  });

  test('omits an absent mode and decodes without one', () {
    final decision = ModeDecision(
      needsConsent: false,
      reasonCodes: ['no_mode', 'gateway_not_configured'],
    );
    final json = wire(decision.toJson());
    expect(json.keys, isNot(contains('mode')));
    expect(json['capabilityWarnings'], isEmpty);
    final decoded = ModeDecision.fromJson(json);
    expect(decoded.mode, isNull);
    expect(wire(decoded.toJson()), json);
  });

  test('requires at least one reason code', () {
    expect(
      () => ModeDecision(
        mode: ExecutionMode.mobile,
        needsConsent: false,
        reasonCodes: [],
      ),
      throwsArgumentError,
    );
    expect(
      () =>
          ModeDecision.fromJson(fixture('mode_decision')..['reasonCodes'] = []),
      throwsDecodeAt(r'$.reasonCodes'),
    );
  });

  test('rejects consent without a mode', () {
    expect(
      () => ModeDecision(needsConsent: true, reasonCodes: ['no_mode']),
      throwsArgumentError,
    );
    final json = fixture('mode_decision')..remove('mode');
    expect(
      () => ModeDecision.fromJson(json),
      throwsDecodeAt(r'$.needsConsent'),
    );
  });

  test('rejects a badly formed code with its index', () {
    expect(
      () => ModeDecision(
        mode: ExecutionMode.mobile,
        needsConsent: false,
        reasonCodes: ['Link Down'],
      ),
      throwsArgumentError,
    );
    expect(
      () => ModeDecision.fromJson(
        fixture('mode_decision')..['reasonCodes'] = ['ok_code', 'Bad Code'],
      ),
      throwsDecodeAt(r'$.reasonCodes[1]'),
    );
    expect(
      () => ModeDecision.fromJson(
        fixture('mode_decision')..['capabilityWarnings'] = [''],
      ),
      throwsDecodeAt(r'$.capabilityWarnings[0]'),
    );
  });

  test('rejects more than 32 reason codes', () {
    expect(
      () => ModeDecision.fromJson(
        fixture('mode_decision')..['reasonCodes'] = List.filled(33, 'x'),
      ),
      throwsDecodeAt(r'$.reasonCodes'),
    );
  });

  test('rejects an unknown field, an unknown mode and a null', () {
    expect(
      () => ModeDecision.fromJson(fixture('mode_decision')..['why'] = 'x'),
      throwsDecodeAt(r'$.why'),
    );
    expect(
      () => ModeDecision.fromJson(fixture('mode_decision')..['mode'] = 'auto'),
      throwsDecodeAt(r'$.mode'),
    );
    expect(
      () => ModeDecision.fromJson(fixture('mode_decision')..['mode'] = null),
      throwsDecodeAt(r'$.mode'),
    );
    expect(
      () => ModeDecision.fromJson(
        fixture('mode_decision')..remove('capabilityWarnings'),
      ),
      throwsDecodeAt(r'$.capabilityWarnings'),
    );
  });

  test('lists cannot be changed afterwards', () {
    final decision = ModeDecision(
      mode: ExecutionMode.mobile,
      needsConsent: false,
      reasonCodes: ['pref_feasible'],
    );
    expect(() => decision.reasonCodes.add('x'), throwsUnsupportedError);
    expect(() => decision.capabilityWarnings.add('x'), throwsUnsupportedError);
  });
}
