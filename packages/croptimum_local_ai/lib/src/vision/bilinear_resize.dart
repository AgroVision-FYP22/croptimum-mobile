// A port of the 8-bit resampling in Pillow's `libImaging/Resample.c`
// (MIT-CMU licence), so the model sees the pixels it was converted and
// verified with.

import 'dart:math' as math;
import 'dart:typed_data';

import 'decoded_image.dart';

const int _precisionBits = 32 - 8 - 2;
const int _half = 1 << (_precisionBits - 1);

/// Resizes like Pillow 13's `resize(..., BILINEAR)`: a triangle filter that
/// widens when shrinking, in two passes, in fixed-point arithmetic.
DecodedImage resizeBilinear(DecodedImage source, int width, int height) {
  if (width < 1 || height < 1) {
    throw ArgumentError('width and height must be positive');
  }
  var current = source;
  // Each pass rounds, so their order shows in the result. Pillow goes down the
  // columns first when the height shrinks far more than the width.
  final shrunk = source.height - height;
  final verticalFirst = shrunk > 0 && shrunk > (source.width - width) * 2;
  if (verticalFirst) current = _vertical(current, height);
  if (width != current.width) current = _horizontal(current, width);
  if (height != current.height) current = _vertical(current, height);
  return current;
}

/// The source samples and their weights behind each output sample.
final class _Filter {
  _Filter(int inSize, int outSize)
    : this._(inSize, outSize, math.max(inSize / outSize, 1.0));

  _Filter._(int inSize, int outSize, double filterScale)
    : taps = filterScale.ceil() * 2 + 1,
      first = Int32List(outSize),
      count = Int32List(outSize),
      weights = Int32List(outSize * (filterScale.ceil() * 2 + 1)) {
    final scale = inSize / outSize;
    final inverse = 1.0 / filterScale;
    final raw = Float64List(taps);
    for (var out = 0; out < outSize; out++) {
      final centre = (out + 0.5) * scale;
      // The support of the triangle filter is one, widened by filterScale.
      final from = math.max((centre - filterScale + 0.5).truncate(), 0);
      final to = math.min((centre + filterScale + 0.5).truncate(), inSize);
      var total = 0.0;
      for (var i = 0; i < to - from; i++) {
        final distance = ((i + from - centre + 0.5) * inverse).abs();
        raw[i] = distance < 1.0 ? 1.0 - distance : 0.0;
        total += raw[i];
      }
      first[out] = from;
      count[out] = to - from;
      for (var i = 0; i < to - from; i++) {
        final weight = total == 0.0 ? raw[i] : raw[i] / total;
        // Weights of a triangle filter are never negative.
        weights[out * taps + i] = (0.5 + weight * (1 << _precisionBits))
            .truncate();
      }
    }
  }

  final int taps;
  final Int32List first;
  final Int32List count;
  final Int32List weights;
}

int _clip(int sum) {
  final value = sum >> _precisionBits;
  return value > 255 ? 255 : value;
}

DecodedImage _horizontal(DecodedImage source, int width) {
  final filter = _Filter(source.width, width);
  final input = source.rgb;
  final output = Uint8List(width * source.height * 3);
  var target = 0;
  for (var y = 0; y < source.height; y++) {
    final row = y * source.width * 3;
    for (var x = 0; x < width; x++) {
      var red = _half, green = _half, blue = _half;
      var at = row + filter.first[x] * 3;
      final base = x * filter.taps;
      for (var i = 0; i < filter.count[x]; i++) {
        final weight = filter.weights[base + i];
        red += input[at] * weight;
        green += input[at + 1] * weight;
        blue += input[at + 2] * weight;
        at += 3;
      }
      output[target++] = _clip(red);
      output[target++] = _clip(green);
      output[target++] = _clip(blue);
    }
  }
  return DecodedImage(rgb: output, width: width, height: source.height);
}

DecodedImage _vertical(DecodedImage source, int height) {
  final filter = _Filter(source.height, height);
  final input = source.rgb;
  final stride = source.width * 3;
  final output = Uint8List(stride * height);
  var target = 0;
  for (var y = 0; y < height; y++) {
    final base = y * filter.taps;
    final top = filter.first[y] * stride;
    for (var column = 0; column < stride; column++) {
      var sum = _half;
      var at = top + column;
      for (var i = 0; i < filter.count[y]; i++) {
        sum += input[at] * filter.weights[base + i];
        at += stride;
      }
      output[target++] = _clip(sum);
    }
  }
  return DecodedImage(rgb: output, width: source.width, height: height);
}
