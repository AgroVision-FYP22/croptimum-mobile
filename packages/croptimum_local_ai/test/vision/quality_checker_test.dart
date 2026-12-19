import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/src/vision/quality_checker.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/images.dart';

/// A box blur of a greyscale image, [radius] pixels each way.
DecodedImage blurred(DecodedImage image, int radius) {
  int level(int x, int y) => image.rgb[(y * image.width + x) * 3];
  DecodedImage pass(int Function(int x, int y, int offset) sample) =>
      grey(image.width, image.height, (x, y) {
        var sum = 0;
        for (var offset = -radius; offset <= radius; offset++) {
          sum += sample(x, y, offset);
        }
        return sum ~/ (2 * radius + 1);
      });
  final across = pass((x, y, o) => level((x + o).clamp(0, image.width - 1), y));
  return pass(
    (x, y, o) =>
        across.rgb[((y + o).clamp(0, image.height - 1) * image.width + x) * 3],
  );
}

void main() {
  final config = VisionConfig();

  (ImageQuality, List<ImageIssue>) check(DecodedImage image) {
    final result = checkQuality(image, config);
    return (result.quality, result.reasons);
  }

  void expectCheck(
    DecodedImage image,
    ImageQuality quality,
    List<ImageIssue> reasons,
  ) {
    final (actualQuality, actualReasons) = check(image);
    expect(actualQuality, quality);
    expect(actualReasons, reasons);
  }

  test('passes a sharp checkerboard', () {
    expectCheck(checkerboard(256), ImageQuality.ok, []);
  });

  test('rejects a heavily blurred image', () {
    expectCheck(blurred(checkerboard(256), 14), ImageQuality.rejected, [
      ImageIssue.blurred,
    ]);
  });

  test('degrades a somewhat blurred image', () {
    expectCheck(blurred(checkerboard(256), 5), ImageQuality.degraded, [
      ImageIssue.blurred,
    ]);
  });

  test('rejects a black image as dark, not as blurred', () {
    expectCheck(grey(128, 128, (_, _) => 0), ImageQuality.rejected, [
      ImageIssue.tooDark,
    ]);
  });

  test('rejects a white image as bright', () {
    expectCheck(grey(128, 128, (_, _) => 255), ImageQuality.rejected, [
      ImageIssue.tooBright,
    ]);
  });

  test('degrades a dim or a washed-out sharp image', () {
    DecodedImage stripes(int low, int high) =>
        grey(128, 128, (x, _) => x.isEven ? low : high);

    expectCheck(stripes(20, 60), ImageQuality.degraded, [ImageIssue.tooDark]);
    expectCheck(stripes(200, 240), ImageQuality.degraded, [
      ImageIssue.tooBright,
    ]);
  });

  test('judges a large image on its thumbnail', () {
    expectCheck(checkerboard(1024, square: 128), ImageQuality.ok, []);
  });

  test('does not judge the focus of a sliver', () {
    expectCheck(grey(600, 2, (_, _) => 128), ImageQuality.ok, []);
  });

  test('labels its thresholds as uncalibrated', () {
    expect(config.calibrated, isFalse);
  });

  test('rejects a reject threshold inside its degraded one', () {
    expect(() => VisionConfig(blurRejectBelow: 90), throwsArgumentError);
    expect(() => VisionConfig(brightRejectAbove: 100), throwsArgumentError);
  });
}
