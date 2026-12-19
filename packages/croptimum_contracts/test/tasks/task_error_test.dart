import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('task_error');
    final error = TaskError(
      TaskErrorCode.rateLimited,
      retryAfterMs: 1500,
      field: 'topic',
    );
    expect(wire(error.toJson()), json);
    expect(wire(TaskError.fromJson(json).toJson()), json);
  });

  test('omits absent optional fields', () {
    expect(TaskError(TaskErrorCode.timeout).toJson(), {'code': 'timeout'});
  });

  test('knows which codes are retryable', () {
    const retryable = {
      'invalid_input': false,
      'unsupported': false,
      'denied': false,
      'incompatible': false,
      'bad_result': false,
      'conflict': false,
      'unavailable': true,
      'pressure': true,
      'timeout': true,
      'rate_limited': true,
      'network': true,
      'interrupted': true,
      'auth': false,
      'cancelled': false,
      'stale': false,
    };
    expect({
      for (final code in TaskErrorCode.values) code.wireName: code.isRetryable,
    }, retryable);
    for (final code in TaskErrorCode.values) {
      expect(TaskErrorCode.fromWire(code.wireName, r'$.code'), code);
    }
  });

  test('rejects an unknown code, negative delay and empty field', () {
    expect(
      () => TaskError.fromJson({'code': 'broken'}),
      throwsDecodeAt(r'$.code'),
    );
    expect(
      () => TaskError.fromJson({'code': 'timeout', 'retryAfterMs': -1}),
      throwsDecodeAt(r'$.retryAfterMs'),
    );
    expect(
      () => TaskError.fromJson({'code': 'timeout', 'field': ''}),
      throwsDecodeAt(r'$.field'),
    );
    expect(
      () => TaskError(TaskErrorCode.timeout, retryAfterMs: -1),
      throwsArgumentError,
    );
    expect(
      () => TaskError(TaskErrorCode.timeout, field: ''),
      throwsArgumentError,
    );
  });
}
