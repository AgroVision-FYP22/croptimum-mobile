import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'decoded_image.dart';
import 'image_decoder.dart';

/// Decodes with the Flutter engine's codecs, which give the same pixels as the
/// Python reference. Only the root isolate can use it.
final class FlutterImageDecoder implements ImageDecoder {
  /// Creates a decoder.
  const FlutterImageDecoder();

  @override
  Future<DecodedImage> decode(Uint8List bytes, {required int maxSide}) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      // Both sizes are upright, so the longest side is the right one to bound.
      final shrink = descriptor.width > maxSide || descriptor.height > maxSide;
      final wide = descriptor.width >= descriptor.height;
      codec = await descriptor.instantiateCodec(
        targetWidth: shrink && wide ? maxSide : null,
        targetHeight: shrink && !wide ? maxSide : null,
      );
      image = (await codec.getNextFrame()).image;
      // Straight alpha: dropping it then matches Pillow's conversion to RGB.
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) throw ImageDecodeException();
      return DecodedImage(
        rgb: await _dropAlphaOffThread(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        ),
        width: image.width,
        height: image.height,
      );
    } on Exception catch (error) {
      if (error is ImageDecodeException) rethrow;
      throw ImageDecodeException();
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

// Top-level, so that the closure sent to the other isolate holds only the
// pixels.
Future<Uint8List> _dropAlphaOffThread(Uint8List rgba) =>
    Isolate.run(() => _withoutAlpha(rgba));

Uint8List _withoutAlpha(Uint8List rgba) {
  final rgb = Uint8List(rgba.length ~/ 4 * 3);
  for (var from = 0, to = 0; to < rgb.length; from += 4, to += 3) {
    rgb[to] = rgba[from];
    rgb[to + 1] = rgba[from + 1];
    rgb[to + 2] = rgba[from + 2];
  }
  return rgb;
}
