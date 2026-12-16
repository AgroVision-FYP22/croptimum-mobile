import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  String uuid(int n) =>
      '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

  Correlation attempt(
    int number, {
    int turn = 2,
    int revision = 1,
    String task = 't1',
    int invocation = 3,
    Site site = Site.cloud,
  }) => Correlation(
    sessionId: SessionId.parse(uuid(1)),
    turnId: TurnId.parse(uuid(turn)),
    revision: revision,
    taskId: TaskId.parse(task),
    invocationId: InvocationId.parse(uuid(invocation)),
    requestId: RequestId.parse(uuid(100 + number)),
    attempt: number,
    op: OperationId.parse('weather.forecast'),
    site: site,
    implId: 'weather.forecast@${site.name}',
    inputDigest: Sha256.parse('b2' * 32),
  );

  test('accepts the latest attempt', () {
    expect(checkReply(attempt(1), latest: attempt(1)), ReplyCheck.accepted);
  });

  test('rejects a slow first try after a retry', () {
    expect(checkReply(attempt(1), latest: attempt(2)), ReplyCheck.staleAttempt);
  });

  test('lets an eligible earlier attempt win during a fallback', () {
    final remote = attempt(1);
    final local = attempt(2, site: Site.local);

    for (final reply in [remote, local]) {
      expect(
        checkReply(reply, latest: local, stillEligible: [remote]),
        ReplyCheck.accepted,
      );
    }
  });

  test('never lets another revision or invocation become eligible', () {
    final old = attempt(1);
    final corrected = attempt(2, revision: 2);
    final rerun = attempt(2, invocation: 4);

    expect(
      checkReply(old, latest: corrected, stillEligible: [old]),
      ReplyCheck.staleRevision,
    );
    expect(
      checkReply(old, latest: rerun, stillEligible: [old]),
      ReplyCheck.staleInvocation,
    );
  });

  test('rejects replies for other work', () {
    for (final other in [attempt(1, turn: 9), attempt(1, task: 't2')]) {
      expect(checkReply(other, latest: attempt(1)), ReplyCheck.unrelated);
    }
  });

  test('rejects a reply that changes what was sent', () {
    expect(
      checkReply(attempt(1, site: Site.local), latest: attempt(1)),
      ReplyCheck.altered,
    );
  });

  test('compares by every field', () {
    expect(attempt(1), attempt(1));
    expect(attempt(1).hashCode, attempt(1).hashCode);
    expect(attempt(1), isNot(attempt(1, site: Site.local)));
  });

  test('rejects impossible numbers', () {
    expect(() => attempt(0), throwsFormatException);
    expect(() => attempt(1, revision: 0), throwsFormatException);
  });

  test('each error code has one wire name and a recovery rule', () {
    final names = ErrorCode.values.map((code) => code.wireName).toSet();

    expect(names, hasLength(ErrorCode.values.length));
    expect(ErrorCode.rateLimited.recovery, Recovery.retry);
    expect(ErrorCode.badResult.recovery, Recovery.none);
    expect(ErrorCode.auth.recovery, Recovery.refreshAuth);
    expect(ErrorCode.stale.recovery, Recovery.fence);
  });
}
