import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Why a task could not be done in the cloud.
///
/// [detail] is a fixed sentence. It never holds the question, a location, a
/// photo, a token or anything the server sent, because it may be logged.
class CloudFailure implements Exception {
  const CloudFailure(this.code, this.detail, {this.retryAfter});

  final TaskFailureCode code;
  final String detail;
  final Duration? retryAfter;

  @override
  String toString() => 'CloudFailure(${code.name}): $detail';
}

/// Whether another bounded attempt may succeed, as the wire codes define it.
/// The two sets of codes share their names.
bool isRetryableFailure(TaskFailureCode code) =>
    TaskErrorCode.values.byName(code.name).isRetryable;
