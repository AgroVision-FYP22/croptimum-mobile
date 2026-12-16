/// A text value whose format is checked once, when it is created.
///
/// Two identifiers are equal only if they are the same kind with the same text.
sealed class Identifier {
  Identifier._(this.value, RegExp syntax, String kind) {
    if (!syntax.hasMatch(value)) {
      throw FormatException('Not a valid $kind', value);
    }
  }

  final String value;

  @override
  bool operator ==(Object other) =>
      other is Identifier &&
      other.runtimeType == runtimeType &&
      other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => value;
}

/// Lowercase, hyphenated. Any UUID version, so server-issued IDs are accepted.
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _taskName = RegExp(r'^[a-z0-9_.]{1,40}$');
final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _operation = RegExp(r'^[a-z][a-z0-9_]{0,31}\.[a-z][a-z0-9_]{0,31}$');

/// One conversation.
final class SessionId extends Identifier {
  SessionId.parse(String value) : super._(value, _uuid, 'session ID');
}

/// One user request within a session.
final class TurnId extends Identifier {
  TurnId.parse(String value) : super._(value, _uuid, 'turn ID');
}

/// One evaluation of a task. A rerun gets a new one.
final class InvocationId extends Identifier {
  InvocationId.parse(String value) : super._(value, _uuid, 'invocation ID');
}

/// One physical attempt, and the idempotency key for delegated work.
final class RequestId extends Identifier {
  RequestId.parse(String value) : super._(value, _uuid, 'request ID');
}

/// A node in one plan, such as `t1`, `synth` or `judge`.
final class TaskId extends Identifier {
  TaskId.parse(String value) : super._(value, _taskName, 'task ID');
}

/// A registered operation as `agent.operation`, such as `weather.forecast`.
final class OperationId extends Identifier {
  OperationId.parse(String value) : super._(value, _operation, 'operation ID');
}

/// A SHA-256 digest as 64 lowercase hex characters.
final class Sha256 extends Identifier {
  Sha256.parse(String value) : super._(value, _sha256, 'SHA-256 digest');
}
