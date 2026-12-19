import 'dart:typed_data';

/// An upright photo as packed 8-bit RGB.
final class DecodedImage {
  /// Wraps [rgb], three bytes per pixel, row by row. The list is not copied.
  DecodedImage({required this.rgb, required this.width, required this.height}) {
    if (width < 1 || height < 1) {
      throw ArgumentError('width and height must be positive');
    }
    if (rgb.length != width * height * 3) {
      throw ArgumentError('rgb must hold width * height * 3 bytes');
    }
  }

  /// Red, green and blue of each pixel.
  final Uint8List rgb;

  /// Width in pixels.
  final int width;

  /// Height in pixels.
  final int height;
}
