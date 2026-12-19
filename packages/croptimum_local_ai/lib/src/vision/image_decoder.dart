import 'dart:typed_data';

import 'decoded_image.dart';

/// Thrown when bytes cannot be decoded as an image.
final class ImageDecodeException implements Exception {
  @override
  String toString() => 'ImageDecodeException';
}

/// Turns image bytes into upright pixels.
abstract interface class ImageDecoder {
  /// Decodes with EXIF orientation applied and the longest side at most
  /// [maxSide]; smaller images are not resized. Throws [ImageDecodeException].
  Future<DecodedImage> decode(Uint8List bytes, {required int maxSide});
}
