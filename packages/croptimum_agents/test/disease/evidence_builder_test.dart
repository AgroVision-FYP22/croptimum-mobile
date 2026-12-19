import 'package:croptimum_agents/src/disease/evidence_builder.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/builders.dart';

void main() {
  test('turns a passage into document evidence and a claim citing it', () {
    final builder = EvidenceBuilder(makePack(kbVersion: 'kb-2025-06'));
    final claim = builder.addPassage(passage('p1', body: 'Dark ringed spots.'));

    final evidence = builder.evidence.single;
    expect(evidence.id, 'e1');
    expect(evidence.sourceId, 'doa-tomato');
    expect(evidence.sourceVersion, 'kb-2025-06');
    expect(evidence.kind, EvidenceKind.document);
    expect(evidence.locator, 'p1');
    expect(evidence.retrievedAt, snapshotDate);
    expect(evidence.extract, 'Dark ringed spots.');
    expect(evidence.freshness, Freshness.dated);
    expect(evidence.issuedAt, isNull);
    expect(claim.id, 'c1');
    expect(claim.text, 'Dark ringed spots.');
    expect(claim.evidenceIds, ['e1']);
  });

  test('numbers evidence and claims in the order added', () {
    final builder = EvidenceBuilder(makePack());
    final first = builder.addPassage(passage('p1'));
    final second = builder.addPassage(passage('p2'));

    expect([first.id, second.id], ['c1', 'c2']);
    expect(second.evidenceIds, ['e2']);
    expect([for (final e in builder.evidence) e.id], ['e1', 'e2']);
  });

  test('turns a distinction into evidence located by its two subjects', () {
    final builder = EvidenceBuilder(makePack());
    final claim = builder.addDistinction(
      Distinction(
        subjectA: 'TOM_EARLY_BLIGHT',
        subjectB: 'TOM_LATE_BLIGHT',
        text: 'Early blight has rings; late blight does not.',
        source: source(),
      ),
    );

    expect(
      builder.evidence.single.locator,
      'distinction:TOM_EARLY_BLIGHT:TOM_LATE_BLIGHT',
    );
    expect(builder.evidence.single.kind, EvidenceKind.document);
    expect(claim.text, 'Early blight has rings; late blight does not.');
    expect(claim.evidenceIds, ['e1']);
  });

  test('cuts a long body to the claim and extract limit', () {
    final builder = EvidenceBuilder(makePack());
    final claim = builder.addPassage(passage('p1', body: 'a' * 2000));

    expect(claim.text.length, Claim.maxTextLength);
    expect(builder.evidence.single.extract, claim.text);
  });

  test('rejects a blank body', () {
    final builder = EvidenceBuilder(makePack());
    expect(
      () => builder.addPassage(passage('p1', body: '   \n ')),
      throwsArgumentError,
    );
    expect(builder.evidence, isEmpty);
  });

  test('hands out a read-only view of the evidence', () {
    final builder = EvidenceBuilder(makePack())..addPassage(passage('p1'));
    expect(() => builder.evidence.clear(), throwsUnsupportedError);
  });
}
