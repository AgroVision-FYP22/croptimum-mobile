import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

ValidationIssue issue() =>
    ValidationIssue(code: 'invalid_input', path: r'$.inputs.crop');

void main() {
  test('issue matches its golden fixture and round trips', () {
    final json = fixture('validation_issue');
    expect(wire(issue().toJson()), json);
    expect(wire(ValidationIssue.fromJson(json).toJson()), json);
  });

  test('result matches its golden fixture and round trips', () {
    final json = fixture('validation_result');
    final result = ValidationResult(ok: false, issues: [issue()]);
    expect(wire(result.toJson()), json);
    expect(wire(ValidationResult.fromJson(json).toJson()), json);
  });

  test('rejects ok disagreeing with issues', () {
    expect(() => ValidationResult(ok: false), throwsArgumentError);
    expect(
      () => ValidationResult(ok: true, issues: [issue()]),
      throwsArgumentError,
    );
    expect(
      () => ValidationResult.fromJson(
        fixture('validation_result')..['ok'] = true,
      ),
      throwsDecodeAt(r'$.ok'),
    );
    expect(
      () => ValidationResult.fromJson({'ok': false, 'issues': <Object?>[]}),
      throwsDecodeAt(r'$.ok'),
    );
  });
}
