import 'package:croptimum_contracts/croptimum_contracts.dart';

/// What a photo must satisfy before it is decoded.
abstract final class ImageLimits {
  /// Largest file accepted.
  static const int maxBytes = 5 * 1024 * 1024;

  /// Most pixels accepted.
  static const int maxPixels = 20000000;

  /// Shortest side accepted, in pixels.
  static const int minSide = 64;

  /// Longest side a photo is decoded to.
  static const int decodeMaxSide = 1024;

  /// The problem with a declared type and size, or null.
  static ImageIssue? checkDeclared(String mime, int bytes) {
    if (!ArtifactRef.mimeTypes.contains(mime)) {
      return ImageIssue.unsupportedType;
    }
    return bytes > maxBytes ? ImageIssue.tooLarge : null;
  }

  /// The problem with a photo's dimensions, or null.
  static ImageIssue? checkDimensions(int width, int height) {
    // Divided, not multiplied: a header can claim sides whose product overflows.
    if (height > 0 && width > maxPixels ~/ height) return ImageIssue.tooLarge;
    return width < minSide || height < minSide ? ImageIssue.tooSmall : null;
  }
}
