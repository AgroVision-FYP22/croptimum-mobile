import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../../support/disease_samples.dart';
import '../../support/fixtures.dart';
import '../../support/matchers.dart';

GuidancePayload payload({
  String subjectId = 'TOM_EARLY_BLIGHT',
  List<GuidanceSection> sections = const [],
  List<String> passageIds = const [],
  List<Claim> findings = const [],
}) => GuidancePayload(
  subjectId: subjectId,
  crop: Crop.tomato,
  sections: sections,
  passageIds: passageIds,
  findings: findings,
);

Map<String, Object?> golden() => fixture('guidance_payload');

void rejects(Map<String, Object?> json, String path) =>
    expect(() => GuidancePayload.fromJson(json), throwsDecodeAt(path));

void main() {
  test('matches its golden fixture and round trips', () {
    final json = golden();
    expect(wire(sampleGuidancePayload().toJson()), json);
    expect(wire(GuidancePayload.fromJson(json).toJson()), json);
  });

  test('round trips a result with no passages', () {
    final json = wire(payload().toJson());
    expect(json['sections'], isEmpty);
    expect(wire(GuidancePayload.fromJson(json).toJson()), json);
  });

  test('claims are the findings', () {
    expect(sampleGuidancePayload().claims.map((c) => c.id), ['c1', 'c2']);
  });

  test('keeps its lists unchangeable', () {
    final built = sampleGuidancePayload();
    expect(() => built.sections.clear(), throwsUnsupportedError);
    expect(() => built.passageIds.add('p3'), throwsUnsupportedError);
    expect(() => built.findings.clear(), throwsUnsupportedError);
  });

  test('rejects an empty subject or passage id', () {
    expect(() => payload(subjectId: ''), throwsArgumentError);
    expect(() => payload(passageIds: ['']), throwsArgumentError);
    rejects(golden()..['subjectId'] = '', r'$.subjectId');
    rejects(golden()..['passageIds'] = [''], r'$.passageIds[0]');
  });

  test('rejects more than six passages or findings', () {
    final ids = [for (var i = 1; i <= 7; i++) 'p$i'];
    final claims = [for (final id in ids) claimNamed(id)];
    expect(() => payload(passageIds: ids), throwsArgumentError);
    expect(() => payload(findings: claims), throwsArgumentError);
    rejects(golden()..['passageIds'] = ids, r'$.passageIds');
    rejects(
      golden()..['findings'] = [for (final claim in claims) claim.toJson()],
      r'$.findings',
    );
  });

  test('rejects a repeated section or passage', () {
    expect(
      () => payload(sections: [GuidanceSection.cause, GuidanceSection.cause]),
      throwsArgumentError,
    );
    expect(() => payload(passageIds: ['p1', 'p1']), throwsArgumentError);
    rejects(golden()..['sections'] = ['cause', 'cause'], r'$.sections');
    rejects(golden()..['passageIds'] = ['p1', 'p1'], r'$.passageIds');
  });

  test('rejects chemical control as a section', () {
    rejects(golden()..['sections'] = ['chemical_control'], r'$.sections[0]');
  });

  test('rejects values of the wrong type', () {
    final wrong = <String, Object>{
      'subjectId': 5,
      'crop': 5,
      'sections': <String, Object?>{},
      'passageIds': 'p1',
      'findings': <String, Object?>{},
    };
    for (final MapEntry(:key, :value) in wrong.entries) {
      rejects(golden()..[key] = value, '\$.$key');
    }
    rejects(golden()..['sections'] = [5], r'$.sections[0]');
    rejects(golden()..['passageIds'] = [5], r'$.passageIds[0]');
    rejects(golden()..['findings'] = ['c1'], r'$.findings[0]');
  });

  test('rejects missing and unknown fields', () {
    for (final key in [
      'subjectId',
      'crop',
      'sections',
      'passageIds',
      'findings',
    ]) {
      rejects(golden()..remove(key), '\$.$key');
    }
    rejects(golden()..['recommendations'] = <Object?>[], r'$.recommendations');
  });
}
