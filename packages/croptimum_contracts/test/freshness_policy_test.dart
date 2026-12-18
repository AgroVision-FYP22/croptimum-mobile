import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  const policy = FreshnessPolicy();
  final issued = DateTime.utc(2026, 12, 16, 1);
  final until = DateTime.utc(2026, 12, 17, 18, 30);
  const tick = Duration(milliseconds: 1);

  EvidenceReference evidence(
    EvidenceKind kind, {
    DateTime? issuedAt,
    DateTime? validUntil,
  }) => EvidenceReference(
    id: 'E1',
    version: 1,
    taskId: 't1',
    sourceId: 'source',
    sourceVersion: '1',
    kind: kind,
    locator: 'record',
    sha256: 'a1' * 32,
    retrievedAt: issued,
    freshness: EvidenceFreshness.unknown,
    issuedAt: issuedAt,
    validUntil: validUntil,
  );

  EvidenceFreshness at(DateTime now, EvidenceReference item) =>
      policy.assess(item, now: now);

  group('forecast', () {
    final item = evidence(
      EvidenceKind.forecast,
      issuedAt: issued,
      validUntil: until,
    );

    test('is current for six hours after issue, then dated', () {
      final limit = issued.add(const Duration(hours: 6));

      expect(at(issued, item), EvidenceFreshness.current);
      expect(at(limit, item), EvidenceFreshness.current);
      expect(at(limit.add(tick), item), EvidenceFreshness.dated);
    });

    test('expires when its window ends', () {
      expect(at(until, item), EvidenceFreshness.dated);
      expect(at(until.add(tick), item), EvidenceFreshness.expired);
    });

    test('with no issue time is unknown, even if just retrieved', () {
      expect(
        at(issued, evidence(EvidenceKind.forecast, validUntil: until)),
        EvidenceFreshness.unknown,
      );
    });

    test('with no validity window is unknown', () {
      expect(
        at(issued, evidence(EvidenceKind.forecast, issuedAt: issued)),
        EvidenceFreshness.unknown,
      );
    });

    test('tolerates a slightly slow phone clock, not a large gap', () {
      final slightly = issued.subtract(const Duration(minutes: 5));

      expect(at(slightly, item), EvidenceFreshness.current);
      expect(at(slightly.subtract(tick), item), EvidenceFreshness.unknown);
    });
  });

  group('document', () {
    test('is current until its review date, then dated', () {
      final guide = evidence(EvidenceKind.document, validUntil: until);

      expect(at(until, guide), EvidenceFreshness.current);
      expect(at(until.add(tick), guide), EvidenceFreshness.dated);
    });

    test('with no review date is unknown', () {
      expect(
        at(issued, evidence(EvidenceKind.document)),
        EvidenceFreshness.unknown,
      );
    });
  });

  test('observations are current only inside a stated window', () {
    final windowed = evidence(
      EvidenceKind.observation,
      issuedAt: issued,
      validUntil: until,
    );

    expect(at(until, windowed), EvidenceFreshness.current);
    expect(at(until.add(tick), windowed), EvidenceFreshness.expired);
    expect(
      at(until, evidence(EvidenceKind.observation, issuedAt: issued)),
      EvidenceFreshness.dated,
    );
    expect(
      at(issued, evidence(EvidenceKind.observation)),
      EvidenceFreshness.unknown,
    );
  });

  group('advice', () {
    final week = issued.add(const Duration(days: 7));
    final forecast = evidence(
      EvidenceKind.forecast,
      issuedAt: issued,
      validUntil: week,
    );

    test('stops resting on a forecast 24 hours after issue', () {
      final limit = issued.add(const Duration(hours: 24));

      expect(policy.supportsAdvice(forecast, now: issued), isTrue);
      expect(policy.supportsAdvice(forecast, now: limit), isTrue);
      expect(policy.supportsAdvice(forecast, now: limit.add(tick)), isFalse);
      expect(at(limit.add(tick), forecast), EvidenceFreshness.dated);
    });

    test('never rests on unknown age or an out-of-date guide', () {
      final noIssue = evidence(EvidenceKind.forecast, validUntil: week);
      final guide = evidence(
        EvidenceKind.document,
        issuedAt: issued,
        validUntil: issued,
      );
      final later = issued.add(const Duration(hours: 1));

      expect(policy.supportsAdvice(noIssue, now: later), isFalse);
      expect(policy.supportsAdvice(guide, now: later), isFalse);
      expect(policy.supportsAdvice(forecast, now: week.add(tick)), isFalse);
    });
  });
}
