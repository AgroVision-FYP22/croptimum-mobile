import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// Why a task attempt produced no result.
enum TaskErrorCode {
  /// The request or an input is not valid.
  invalidInput('invalid_input'),

  /// The implementation cannot do this.
  unsupported('unsupported'),

  /// Policy or permission forbids it.
  denied('denied'),

  /// Versions or signatures do not match.
  incompatible('incompatible'),

  /// A result failed validation.
  badResult('bad_result'),

  /// It clashes with existing state.
  conflict('conflict'),

  /// A model, pack or service is missing.
  unavailable('unavailable', isRetryable: true),

  /// The device is short of resources.
  pressure('pressure', isRetryable: true),

  /// The deadline passed.
  timeout('timeout', isRetryable: true),

  /// Too many requests.
  rateLimited('rate_limited', isRetryable: true),

  /// The connection failed.
  network('network', isRetryable: true),

  /// Stopped unexpectedly.
  interrupted('interrupted', isRetryable: true),

  /// Sign-in is missing or expired.
  auth('auth'),

  /// The caller cancelled it.
  cancelled('cancelled'),

  /// Its inputs are no longer current.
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
  /// Creates a failure with the given [code].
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

  /// What went wrong.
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
