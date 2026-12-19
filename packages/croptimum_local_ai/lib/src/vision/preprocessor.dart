import 'dart:typed_data';

import 'bilinear_resize.dart';
import 'decoded_image.dart';
import 'vision_manifest.dart';

/// The model's input tensor for [image], as the manifest's [input] says: an
/// `Int8List` or a `Float32List`, row by row, red first.
TypedData preprocess(DecodedImage image, InputSpec input) {
  final pixels = resizeBilinear(image, input.width, input.height).rgb;
  double real(int pixel, int channel) =>
      (pixel - input.mean[channel]) / input.std[channel];
  switch (input.dtype) {
    case TensorDtype.float32:
      final tensor = Float32List(pixels.length);
      for (var i = 0; i < pixels.length; i++) {
        tensor[i] = real(pixels[i], i % 3);
      }
      return tensor;
    case TensorDtype.int8:
      // One entry per channel and pixel value.
      final table = Int8List(3 * 256);
      for (var channel = 0; channel < 3; channel++) {
        for (var pixel = 0; pixel < 256; pixel++) {
          final steps = real(pixel, channel) / input.scale;
          table[channel * 256 + pixel] =
              (_roundHalfEven(steps) + input.zeroPoint).clamp(-128, 127);
        }
      }
      final tensor = Int8List(pixels.length);
      for (var i = 0; i < pixels.length; i++) {
        tensor[i] = table[(i % 3) * 256 + pixels[i]];
      }
      return tensor;
  }
}

/// Rounds as NumPy does in the conversion: halves go to the even neighbour.
int _roundHalfEven(double value) {
  final floor = value.floor();
  final rest = value - floor;
  if (rest > 0.5 || (rest == 0.5 && floor.isOdd)) return floor + 1;
  return floor;
}
