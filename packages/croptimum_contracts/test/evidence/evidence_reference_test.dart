import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('evidence_reference');
    expect(wire(sampleEvidence().toJson()), json);
    expect(wire(EvidenceReference.fromJson(json).toJson()), json);
  });

  test('omits absent optional fields', () {
    final json = fixture('evidence_reference')
      ..remove('issuedAt')
      ..remove('validUntil')
      ..remove('extract');
    expect(wire(EvidenceReference.fromJson(json).toJson()), json);
  });

  test('allows an extract of 512 characters but not 513', () {
    final longest = fixture('evidence_reference')..['extract'] = 'x' * 512;
    expect(EvidenceReference.fromJson(longest).extract, hasLength(512));
    final tooLong = fixture('evidence_reference')..['extract'] = 'x' * 513;
    expect(
      () => EvidenceReference.fromJson(tooLong),
      throwsDecodeAt(r'$.extract'),
    );
    expect(
      () => EvidenceReference(
        id: 'e',
        sourceId: 's',
        sourceVersion: '1',
        kind: EvidenceKind.document,
        locator: 'l',
        retrievedAt: DateTime.utc(2026),
        extract: 'x' * 513,
        freshness: Freshness.dated,
      ),
      throwsArgumentError,
    );
  });

  test('has the documented kinds and freshness values', () {
    expect(EvidenceKind.values.map((k) => k.wireName), [
      'document',
      'observation',
      'forecast',
      'model',
      'user',
    ]);
    expect(Freshness.values.map((f) => f.wireName), [
      'current',
      'dated',
      'expired',
      'unknown',
    ]);
  });

  test('rejects an unknown kind or freshness', () {
    for (final key in ['kind', 'freshness']) {
      final json = fixture('evidence_reference')..[key] = 'rumour';
      expect(() => EvidenceReference.fromJson(json), throwsDecodeAt('\$.$key'));
    }
  });
}
