import '../common/ids.dart';
import '../execution/site.dart';
import '../tasks/correlation.dart';
import '../tasks/gap.dart';
import '../tasks/task_error.dart';
import 'json_reader.dart';

/// JSON form of [Correlation]. It carries the schema version `v`.
abstract final class CorrelationCodec {
  static const int version = 1;

  static Map<String, Object?> toJson(Correlation c) => {
    'v': version,
    'sessionId': c.sessionId.value,
    'turnId': c.turnId.value,
    'revision': c.revision,
    'taskId': c.taskId.value,
    'invocationId': c.invocationId.value,
    'requestId': c.requestId.value,
    'attempt': c.attempt,
    'op': c.op.value,
    'site': c.site.name,
    'implId': c.implId,
    'inputDigest': c.inputDigest.value,
  };

  static Correlation read(JsonReader r) {
    r.version(version);
    return Correlation(
      sessionId: r.parsed('sessionId', SessionId.parse),
      turnId: r.parsed('turnId', TurnId.parse),
      revision: r.integer('revision'),
      taskId: r.parsed('taskId', TaskId.parse),
      invocationId: r.parsed('invocationId', InvocationId.parse),
      requestId: r.parsed('requestId', RequestId.parse),
      attempt: r.integer('attempt'),
      op: r.parsed('op', OperationId.parse),
      site: r.choice('site', Site.values.asNameMap()),
      implId: r.string('implId'),
      inputDigest: r.parsed('inputDigest', Sha256.parse),
    );
  }
}

abstract final class TaskErrorCodec {
  static final Map<String, ErrorCode> _codes = {
    for (final code in ErrorCode.values) code.wireName: code,
  };

  static Map<String, Object?> toJson(TaskError error) => {
    'code': error.code.wireName,
    'retryAfterMs': ?error.retryAfterMs,
    'field': ?error.field,
  };

  static TaskError read(JsonReader r) => TaskError(
    code: r.choice('code', _codes),
    retryAfterMs: r.optional('retryAfterMs', r.integer),
    field: r.optional('field', r.string),
  );
}

abstract final class GapCodec {
  static Map<String, Object?> toJson(Gap gap) => {
    'code': gap.code,
    'taskId': gap.taskId.value,
    'detail': ?gap.detail,
  };

  static Gap read(JsonReader r) => Gap(
    code: r.string('code'),
    taskId: r.parsed('taskId', TaskId.parse),
    detail: r.optional('detail', r.string),
  );
}
