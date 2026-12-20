import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

Subject subject({String subjectId = 's', String displayName = 'Blight'}) =>
    Subject(
      subjectId: subjectId,
      crop: Crop.tomato,
      displayName: displayName,
      isPest: false,
      isHealthy: false,
      hasVisualClass: true,
    );

List<Subject> subjects(int count) => [
  for (var i = 0; i < count; i++) subject(subjectId: 's$i'),
];

Source source({
  String sourceId = 'doa-hordi-tomato',
  String? sha256,
  DateTime? retrievedAt,
}) => Source(
  sourceId: sourceId,
  title: 'Tomato',
  publisher: 'Department of Agriculture',
  url: 'https://example.org/tomato',
  version: '1',
  sha256: sha256 ?? 'a' * 64,
  retrievedAt: retrievedAt ?? DateTime.utc(2026, 8, 25),
);

Passage passage({String passageId = 'p1', String body = 'Dark spots.'}) =>
    Passage(
      passageId: passageId,
      subjectId: 's',
      crop: Crop.tomato,
      section: GuidanceSection.symptoms,
      body: body,
      source: source(),
    );

Distinction distinction({
  String subjectA = 'a',
  String subjectB = 'b',
  String text = 'Differs.',
}) => Distinction(
  subjectA: subjectA,
  subjectB: subjectB,
  text: text,
  source: source(),
);

PackInfo pack({String packVersion = '1.0.0'}) => PackInfo(
  packId: 'croptimum.disease',
  packVersion: packVersion,
  kbVersion: '2026-08-25-a',
  reviewStatus: ReviewStatus.unreviewed,
);

void main() {
  test('rejects empty identifiers and names', () {
    expect(() => pack(packVersion: ''), throwsArgumentError);
    expect(() => subject(subjectId: ''), throwsArgumentError);
    expect(() => subject(displayName: ''), throwsArgumentError);
    expect(() => source(sourceId: ''), throwsArgumentError);
    expect(() => passage(passageId: ''), throwsArgumentError);
    expect(() => passage(body: ''), throwsArgumentError);
    expect(() => distinction(subjectA: ''), throwsArgumentError);
    expect(() => distinction(text: ''), throwsArgumentError);
  });

  test('accepts passage and distinction text longer than other strings', () {
    final long = 'x' * 10000;
    expect(passage(body: long).body, long);
    expect(distinction(text: long).text, long);
  });

  test('needs a source digest and a UTC retrieval time', () {
    expect(() => source(sha256: 'sha256:${'a' * 64}'), throwsArgumentError);
    expect(
      () => source(retrievedAt: DateTime(2026, 8, 25)),
      throwsArgumentError,
    );
  });

  test('takes two to five subjects as ambiguous', () {
    for (final count in [2, 5]) {
      final built = Ambiguous(subjects(count));
      expect(built.subjects, hasLength(count));
      expect(() => built.subjects.clear(), throwsUnsupportedError);
    }
    for (final count in [0, 1, 6]) {
      expect(() => Ambiguous(subjects(count)), throwsArgumentError);
    }
  });

  test('rejects a repeated subject among ambiguous ones', () {
    for (final ids in [
      ['a', 'a'],
      ['a', 'b', 'a'],
    ]) {
      expect(
        () => Ambiguous([for (final id in ids) subject(subjectId: id)]),
        throwsArgumentError,
      );
    }
  });

  test('rejects a distinction between a subject and itself', () {
    expect(() => distinction(subjectB: 'a'), throwsArgumentError);
  });

  test('has three resolutions that a switch covers', () {
    String describe(SubjectResolution resolution) => switch (resolution) {
      Resolved(:final subject) => subject.subjectId,
      Ambiguous(:final subjects) => '${subjects.length}',
      NotFound() => 'none',
    };

    expect(describe(Resolved(subject())), 's');
    expect(describe(Ambiguous(subjects(2))), '2');
    expect(describe(const NotFound()), 'none');
  });

  test('reads the review status stored in a pack', () {
    expect(ReviewStatus.fromWire('reviewed', r'$'), ReviewStatus.reviewed);
    expect(ReviewStatus.fromWire('unreviewed', r'$'), ReviewStatus.unreviewed);
    expect(() => ReviewStatus.fromWire('draft', r'$'), throwsDecodeAt(r'$'));
  });
}
