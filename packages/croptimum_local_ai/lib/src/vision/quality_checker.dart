import 'dart:math' as math;
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'bilinear_resize.dart';
import 'decoded_image.dart';
import 'vision_config.dart';

const int _thumbnailSide = 256;

/// Judges blur and exposure on a greyscale thumbnail.
ImageAssessment checkQuality(DecodedImage image, VisionConfig config) {
  final thumbnail = _thumbnail(image);
  final grey = _grey(thumbnail);
  var sum = 0;
  for (final value in grey) {
    sum += value;
  }
  final luminance = sum / grey.length;

  final rejected = <ImageIssue>[];
  final degraded = <ImageIssue>[];
  if (luminance < config.darkRejectBelow) {
    rejected.add(ImageIssue.tooDark);
  } else if (luminance < config.darkDegradedBelow) {
    degraded.add(ImageIssue.tooDark);
  } else if (luminance > config.brightRejectAbove) {
    rejected.add(ImageIssue.tooBright);
  } else if (luminance > config.brightDegradedAbove) {
    degraded.add(ImageIssue.tooBright);
  }

  // A badly exposed photo has little contrast, which says nothing about focus.
  if (rejected.isEmpty && thumbnail.width > 2 && thumbnail.height > 2) {
    final sharpness = _laplacianVariance(
      grey,
      thumbnail.width,
      thumbnail.height,
    );
    if (sharpness < config.blurRejectBelow) {
      rejected.add(ImageIssue.blurred);
    } else if (sharpness < config.blurDegradedBelow) {
      degraded.add(ImageIssue.blurred);
    }
  }

  final quality = rejected.isNotEmpty
      ? ImageQuality.rejected
      : degraded.isNotEmpty
      ? ImageQuality.degraded
      : ImageQuality.ok;
  return ImageAssessment(quality: quality, reasons: [...rejected, ...degraded]);
}

DecodedImage _thumbnail(DecodedImage image) {
  final longest = math.max(image.width, image.height);
  if (longest <= _thumbnailSide) return image;
  final scale = _thumbnailSide / longest;
  return resizeBilinear(
    image,
    math.max((image.width * scale).round(), 1),
    math.max((image.height * scale).round(), 1),
  );
}

Uint8List _grey(DecodedImage image) {
  final rgb = image.rgb;
  final grey = Uint8List(image.width * image.height);
  for (var i = 0; i < grey.length; i++) {
    grey[i] =
        (299 * rgb[i * 3] +
            587 * rgb[i * 3 + 1] +
            114 * rgb[i * 3 + 2] +
            500) ~/
        1000;
  }
  return grey;
}

double _laplacianVariance(Uint8List grey, int width, int height) {
  var sum = 0.0;
  var squares = 0.0;
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final at = y * width + x;
      final value =
          grey[at - 1] +
          grey[at + 1] +
          grey[at - width] +
          grey[at + width] -
          4 * grey[at];
      sum += value;
      squares += value * value;
    }
  }
  final count = (width - 2) * (height - 2);
  final mean = sum / count;
  return squares / count - mean * mean;
}
