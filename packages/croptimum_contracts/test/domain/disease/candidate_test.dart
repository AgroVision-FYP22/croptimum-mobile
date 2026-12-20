import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../../support/disease_samples.dart';
import '../../support/fixtures.dart';
import '../../support/matchers.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('candidate');
    expect(wire(sampleCandidate().toJson()), json);
    expect(wire(Candidate.fromJson(json).toJson()), json);
  });

  test('omits an absent calibration id', () {
    final candidate = Candidate(subjectId: 's', visualLabel: 'l', score: 0.5);
    expect(candidate.toJson().keys, isNot(contains('calibrationId')));
  });

  test('accepts scores at both ends of 0 to 1', () {
    for (final score in [0.0, 1.0]) {
      final json = wire(sampleCandidate(score: score).toJson());
      expect(Candidate.fromJson(json).score, score);
    }
  });

  test('rejects a score outside 0 to 1', () {
    for (final score in [-0.01, 1.01, double.nan, double.infinity]) {
      expect(() => sampleCandidate(score: score), throwsArgumentError);
      expect(
        () => Candidate.fromJson(fixture('candidate')..['score'] = score),
        throwsDecodeAt(r'$.score'),
      );
    }
  });

  test('rejects empty strings', () {
    expect(() => sampleCandidate(subjectId: ''), throwsArgumentError);
    expect(() => sampleCandidate(visualLabel: ''), throwsArgumentError);
    for (final key in ['subjectId', 'visualLabel', 'calibrationId']) {
      expect(
        () => Candidate.fromJson(fixture('candidate')..[key] = ''),
        throwsDecodeAt('\$.$key'),
      );
    }
  });

  test('rejects values of the wrong type', () {
    final wrong = <String, Object>{
      'subjectId': 5,
      'visualLabel': <Object?>[],
      'score': '0.5',
      'calibrationId': true,
    };
    for (final MapEntry(:key, :value) in wrong.entries) {
      expect(
        () => Candidate.fromJson(fixture('candidate')..[key] = value),
        throwsDecodeAt('\$.$key'),
      );
    }
  });

  test('rejects an explicit null and unknown fields', () {
    expect(
      () => Candidate.fromJson(fixture('candidate')..['calibrationId'] = null),
      throwsDecodeAt(r'$.calibrationId'),
    );
    expect(
      () => Candidate.fromJson(fixture('candidate')..['probability'] = 0.5),
      throwsDecodeAt(r'$.probability'),
    );
  });
}
