import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

VisionCoverage coverage({
  String modelId = 'leaf',
  String modelVersion = '1',
  Map<Crop, List<String>>? labelsByCrop,
}) => VisionCoverage(
  modelId: modelId,
  modelVersion: modelVersion,
  labelsByCrop:
      labelsByCrop ??
      {
        Crop.potato: ['Potato___healthy'],
      },
);

void main() {
  group('VisionCoverage', () {
    test('copies its labels so they cannot be changed', () {
      final labels = ['Potato___healthy'];
      final byCrop = {Crop.potato: labels};
      final built = coverage(labelsByCrop: byCrop);
      labels.clear();
      byCrop.clear();
      expect(built.labelsByCrop[Crop.potato], ['Potato___healthy']);
      expect(() => built.labelsByCrop.clear(), throwsUnsupportedError);
      expect(
        () => built.labelsByCrop[Crop.potato]!.clear(),
        throwsUnsupportedError,
      );
    });

    test('rejects empty identity and labels', () {
      expect(() => coverage(modelId: ''), throwsArgumentError);
      expect(() => coverage(modelVersion: ''), throwsArgumentError);
      expect(
        () => coverage(
          labelsByCrop: {
            Crop.potato: [''],
          },
        ),
        throwsArgumentError,
      );
    });
  });

  test('VisionCoverage rejects a crop with no labels or a repeated one', () {
    for (final labels in [
      <String>[],
      ['Potato___healthy', 'Potato___healthy'],
    ]) {
      expect(
        () => coverage(labelsByCrop: {Crop.potato: labels}),
        throwsArgumentError,
      );
    }
    expect(coverage(labelsByCrop: {}).labelsByCrop, isEmpty);
  });

  group('ImageAssessment', () {
    test('rejects a repeated reason', () {
      expect(
        () => ImageAssessment(
          quality: ImageQuality.rejected,
          reasons: [ImageIssue.blurred, ImageIssue.blurred],
        ),
        throwsArgumentError,
      );
    });

    test('is ok without reasons', () {
      expect(ImageAssessment(quality: ImageQuality.ok).reasons, isEmpty);
    });

    test('gives a reason when degraded or rejected', () {
      for (final quality in [ImageQuality.degraded, ImageQuality.rejected]) {
        final built = ImageAssessment(
          quality: quality,
          reasons: [ImageIssue.blurred],
        );
        expect(built.reasons, [ImageIssue.blurred]);
        expect(() => built.reasons.clear(), throwsUnsupportedError);
        expect(() => ImageAssessment(quality: quality), throwsArgumentError);
      }
    });

    test('rejects a reason on an ok photo', () {
      expect(
        () => ImageAssessment(
          quality: ImageQuality.ok,
          reasons: [ImageIssue.tooDark],
        ),
        throwsArgumentError,
      );
    });
  });

  group('LabelScore', () {
    test('accepts scores at both ends of 0 to 1', () {
      for (final score in [0.0, 1.0]) {
        expect(LabelScore(visualLabel: 'l', score: score).score, score);
      }
    });

    test('rejects a score outside 0 to 1 and an empty label', () {
      for (final score in [-0.01, 1.01, double.nan, double.infinity]) {
        expect(
          () => LabelScore(visualLabel: 'l', score: score),
          throwsArgumentError,
        );
      }
      expect(
        () => LabelScore(visualLabel: '', score: 0.5),
        throwsArgumentError,
      );
    });
  });

  test('names qualities and issues', () {
    expect(ImageQuality.values.map((v) => v.wireName), [
      'ok',
      'degraded',
      'rejected',
    ]);
    expect(ImageIssue.values.map((v) => v.wireName), [
      'corrupt',
      'too_large',
      'too_small',
      'unsupported_type',
      'blurred',
      'too_dark',
      'too_bright',
    ]);
    for (final issue in ImageIssue.values) {
      expect(ImageIssue.fromWire(issue.wireName, r'$'), issue);
    }
    for (final quality in ImageQuality.values) {
      expect(ImageQuality.fromWire(quality.wireName, r'$'), quality);
    }
  });
}
