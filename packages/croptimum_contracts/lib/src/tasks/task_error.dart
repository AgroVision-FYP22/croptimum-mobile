/// What the Executor may do after an error.
enum Recovery {
  /// Terminal for this request.
  none,

  /// A bounded retry is allowed.
  retry,

  /// One shared credential refresh is allowed.
  refreshAuth,

  /// The attempt must not commit anything.
  fence,
}

/// Why an attempt did not produce a result.
enum ErrorCode {
  invalidInput('invalid_input', Recovery.none),
  unsupported('unsupported', Recovery.none),
  denied('denied', Recovery.none),
  incompatible('incompatible', Recovery.none),
  badResult('bad_result', Recovery.none),
  conflict('conflict', Recovery.none),
  unavailable('unavailable', Recovery.retry),
  pressure('pressure', Recovery.retry),
  timeout('timeout', Recovery.retry),
  rateLimited('rate_limited', Recovery.retry),
  network('network', Recovery.retry),
  interrupted('interrupted', Recovery.retry),
  auth('auth', Recovery.refreshAuth),
  cancelled('cancelled', Recovery.fence),
  stale('stale', Recovery.fence);

  const ErrorCode(this.wireName, this.recovery);

  /// The spelling used in JSON.
  final String wireName;
  final Recovery recovery;
}

final class TaskError {
  /// Throws [FormatException] for a negative delay or an empty field name.
  TaskError({required this.code, this.retryAfterMs, this.field}) {
    if (retryAfterMs != null && retryAfterMs! < 0) {
      throw const FormatException('retryAfterMs must not be negative');
    }
    if (field != null && field!.isEmpty) {
      throw const FormatException('field must not be empty');
    }
  }

  final ErrorCode code;

  /// The shortest wait the provider asked for.
  final int? retryAfterMs;

  /// The input at fault, such as `date`.
  final String? field;

  @override
  bool operator ==(Object other) =>
      other is TaskError &&
      other.code == code &&
      other.retryAfterMs == retryAfterMs &&
      other.field == field;

  @override
  int get hashCode => Object.hash(code, retryAfterMs, field);

  @override
  String toString() => 'TaskError(${code.wireName})';
}
