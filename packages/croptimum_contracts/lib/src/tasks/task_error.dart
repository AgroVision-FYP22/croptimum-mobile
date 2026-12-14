import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// Why a task attempt produced no result.
enum TaskErrorCode {
  invalidInput('invalid_input'),
  unsupported('unsupported'),
  denied('denied'),
  incompatible('incompatible'),
  badResult('bad_result'),
  conflict('conflict'),
  unavailable('unavailable', isRetryable: true),
  pressure('pressure', isRetryable: true),
  timeout('timeout', isRetryable: true),
  rateLimited('rate_limited', isRetryable: true),
  network('network', isRetryable: true),
  interrupted('interrupted', isRetryable: true),
  auth('auth'),
  cancelled('cancelled'),
  stale('stale');

  const TaskErrorCode(this.wireName, {this.isRetryable = false});

  /// Name used in JSON.
  final String wireName;

  /// Whether another bounded attempt may succeed.
  final bool isRetryable;

  /// Decodes a wire name found at [path].
  static TaskErrorCode fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// A typed failure.
final class TaskError {
  TaskError(this.code, {this.retryAfterMs, this.field}) {
    if (retryAfterMs case final ms?) checkAtLeast(ms, 0, 'retryAfterMs');
    if (field case final name?) checkString(name, 'field');
  }

  /// Decodes an error found at [path].
  static TaskError fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = TaskError(
      r.requireEnum('code', TaskErrorCode.fromWire),
      retryAfterMs: r.optionalInt('retryAfterMs', min: 0),
      field: r.optionalString('field'),
    );
    r.done();
    return value;
  }

  final TaskErrorCode code;

  /// How long to wait before retrying.
  final int? retryAfterMs;

  /// The input that was rejected.
  final String? field;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'code': code.wireName,
    'retryAfterMs': ?retryAfterMs,
    'field': ?field,
  };
}
