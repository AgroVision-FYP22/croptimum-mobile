import '../common/ids.dart';
import '../execution/site.dart';

/// Says which attempt of which task a request or result belongs to.
///
/// A result must echo the correlation of its request unchanged.
final class Correlation {
  /// Throws [FormatException] if [revision] or [attempt] is below 1 or
  /// [implId] is empty.
  Correlation({
    required this.sessionId,
    required this.turnId,
    required this.revision,
    required this.taskId,
    required this.invocationId,
    required this.requestId,
    required this.attempt,
    required this.op,
    required this.site,
    required this.implId,
    required this.inputDigest,
  }) {
    if (revision < 1 || attempt < 1) {
      throw const FormatException('revision and attempt start at 1');
    }
    if (implId.isEmpty) throw const FormatException('implId must not be empty');
  }

  final SessionId sessionId;
  final TurnId turnId;

  /// Goes up when the user corrects the turn.
  final int revision;
  final TaskId taskId;

  /// One evaluation of the task.
  final InvocationId invocationId;

  /// The idempotency key. A retransmission keeps it.
  final RequestId requestId;

  /// Goes up with each physical try within one invocation.
  final int attempt;
  final OperationId op;
  final Site site;
  final String implId;
  final Sha256 inputDigest;

  @override
  bool operator ==(Object other) =>
      other is Correlation &&
      other.sessionId == sessionId &&
      other.turnId == turnId &&
      other.revision == revision &&
      other.taskId == taskId &&
      other.invocationId == invocationId &&
      other.requestId == requestId &&
      other.attempt == attempt &&
      other.op == op &&
      other.site == site &&
      other.implId == implId &&
      other.inputDigest == inputDigest;

  @override
  int get hashCode => Object.hash(
    sessionId,
    turnId,
    revision,
    taskId,
    invocationId,
    requestId,
    attempt,
    op,
    site,
    implId,
    inputDigest,
  );

  @override
  String toString() => 'Correlation($taskId, r$revision, attempt $attempt)';
}

/// Whether a reply may be committed, and if not, why.
enum ReplyCheck {
  accepted,

  /// Another session, turn or task.
  unrelated,

  /// Produced before the user's latest correction.
  staleRevision,

  /// Produced for an earlier evaluation of the task.
  staleInvocation,

  /// A try that a later one replaced.
  staleAttempt,

  /// Claims a known request but does not echo it faithfully.
  altered,
}

/// Compares a [reply] with the [latest] dispatched attempt of its task.
///
/// Only the latest attempt is accepted, so a slow first try cannot overwrite a
/// retry. The one exception is a fallback started while an earlier outcome is
/// still unknown: list that attempt in [stillEligible] and the first valid
/// reply may win. Entries from another revision or invocation are ignored.
/// Nothing passes [stillEligible] yet; leave it empty until the Executor has
/// that fallback.
///
/// This does not detect duplicates; the Blackboard does, when it commits.
ReplyCheck checkReply(
  Correlation reply, {
  required Correlation latest,
  Iterable<Correlation> stillEligible = const [],
}) {
  if (reply.sessionId != latest.sessionId ||
      reply.turnId != latest.turnId ||
      reply.taskId != latest.taskId) {
    return ReplyCheck.unrelated;
  }
  if (reply.revision != latest.revision) return ReplyCheck.staleRevision;
  if (reply.invocationId != latest.invocationId) {
    return ReplyCheck.staleInvocation;
  }
  if (reply == latest || stillEligible.contains(reply)) {
    return ReplyCheck.accepted;
  }
  final known = [latest, ...stillEligible];
  return known.any((sent) => sent.requestId == reply.requestId)
      ? ReplyCheck.altered
      : ReplyCheck.staleAttempt;
}
