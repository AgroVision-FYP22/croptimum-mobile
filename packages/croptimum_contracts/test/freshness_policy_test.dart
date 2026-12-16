import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  const policy = FreshnessPolicy();
  final issued = Instant.parse('2026-12-16T01:00:00.000Z');
  final until = Instant.parse('2026-12-17T18:30:00.000Z');
  const tick = Duration(milliseconds: 1);

  EvidenceReference evidence(
    EvidenceKind kind, {
    Instant? issuedAt,
    Instant? validUntil,
  }) => EvidenceReference(
    id: 'E1',
    version: 1,
    taskId: TaskId.parse('t1'),
    sourceId: 'source',
    sourceVersion: '1',
    kind: kind,
    locator: 'record',
    sha256: Sha256.parse('a1' * 32),
    retrievedAt: issued,
    issuedAt: issuedAt,
    validUntil: validUntil,
  );

  Freshness at(Instant now, EvidenceReference item) =>
      policy.assess(item, now: now);

  group('forecast', () {
    final item = evidence(
      EvidenceKind.forecast,
      issuedAt: issued,
      validUntil: until,
    );

    test('is current up to six hours after issue, then dated', () {
      final limit = issued.add(const Duration(hours: 6));

      expect(at(issued, item), Freshness.current);
      expect(at(limit, item), Freshness.current);
      expect(at(limit.add(tick), item), Freshness.dated);
    });

    test('expires when its window ends', () {
      expect(at(until, item), Freshness.dated);
      expect(at(until.add(tick), item), Freshness.expired);
    });

    // The cloud's weather results carry no issue time today.
    test('with no issue time is unknown, even if just retrieved', () {
      final noIssue = evidence(EvidenceKind.forecast, validUntil: until);
      final bare = evidence(EvidenceKind.forecast);

      expect(at(issued, noIssue), Freshness.unknown);
      expect(at(issued, bare), Freshness.unknown);
    });

    test('with no validity window is unknown', () {
      final open = evidence(EvidenceKind.forecast, issuedAt: issued);

      expect(at(issued, open), Freshness.unknown);
    });

    test('tolerates a slightly slow phone clock, not a large gap', () {
      final slightly = issued.add(const Duration(minutes: -5));

      expect(at(slightly, item), Freshness.current);
      expect(at(slightly.add(-tick), item), Freshness.unknown);
    });
  });

  group('document', () {
    test('is current until its review date, then dated', () {
      final guide = evidence(EvidenceKind.document, validUntil: until);

      expect(at(until, guide), Freshness.current);
      expect(at(until.add(tick), guide), Freshness.dated);
    });

    test('with no review date is unknown', () {
      expect(at(issued, evidence(EvidenceKind.document)), Freshness.unknown);
    });
  });

  test('other kinds are current only inside a stated window', () {
    for (final kind in [
      EvidenceKind.observation,
      EvidenceKind.model,
      EvidenceKind.user,
    ]) {
      final windowed = evidence(kind, issuedAt: issued, validUntil: until);

      expect(at(until, windowed), Freshness.current);
      expect(at(until.add(tick), windowed), Freshness.expired);
      expect(at(until, evidence(kind, issuedAt: issued)), Freshness.dated);
      expect(at(issued, evidence(kind)), Freshness.unknown);
    }
  });
}
