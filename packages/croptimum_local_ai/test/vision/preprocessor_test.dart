import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/src/vision/preprocessor.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/images.dart';
import '../support/manifests.dart';

InputSpec spec([Map<String, Object?> input = const {}]) =>
    VisionManifest.fromJson(manifestJson(input: input)).input;

void main() {
  // Red is the column, green the row, blue constant.
  final two = pixels(2, 2, (x, y) => (x * 100, y * 200, 255));

  test('shifts a 2×2 image by the int8 zero point', () {
    final tensor = preprocess(two, spec());

    expect(tensor, isA<Int8List>());
    expect(tensor, [
      -128, -128, 127, -28, -128, 127, //
      -128, 72, 127, -28, 72, 127,
    ]);
  });

  test('resizes a 4×4 image before quantising', () {
    final image = grey(4, 4, (x, _) => x * 70);

    expect(preprocess(image, spec()), [
      -78, -78, -78, 32, 32, 32, //
      -78, -78, -78, 32, 32, 32,
    ]);
  });

  test('normalises each channel for a float input', () {
    final tensor = preprocess(
      two,
      VisionManifest.fromJson(
        manifestJson(
          input: {
            'dtype': 'float32',
            'mean': [50, 100, 155],
            'std': [50, 100, 200],
          },
          edit: (json) =>
              ((json['files']! as List).single as Map)['variant'] = 'float32',
        ),
      ).input,
    );

    expect(tensor, isA<Float32List>());
    expect(tensor, [
      -1.0, -1.0, 0.5, 1.0, -1.0, 0.5, //
      -1.0, 1.0, 0.5, 1.0, 1.0, 0.5,
    ]);
  });

  test('rounds halves to even, as NumPy does', () {
    final image = grey(2, 2, (x, y) => [1, 3, 5, 7][y * 2 + x]);

    final tensor = preprocess(image, spec({'scale': 2.0, 'zeroPoint': 0}));

    expect((tensor as Int8List).map((v) => v).toList(), [
      0, 0, 0, 2, 2, 2, //
      2, 2, 2, 4, 4, 4,
    ]);
  });

  test('clips to the int8 range', () {
    final image = grey(2, 2, (x, _) => x * 255);

    final tensor = preprocess(image, spec({'scale': 0.5, 'zeroPoint': -100}));

    expect((tensor as Int8List).toSet(), {-100, 127});
  });
}
