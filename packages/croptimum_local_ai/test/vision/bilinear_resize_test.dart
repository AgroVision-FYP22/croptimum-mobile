import 'package:croptimum_local_ai/src/vision/bilinear_resize.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/images.dart';

List<int> reds(List<int> rgb) => [
  for (var i = 0; i < rgb.length; i += 3) rgb[i],
];

void main() {
  test('keeps an image that already has the size', () {
    final image = checkerboard(8, square: 2);

    expect(resizeBilinear(image, 8, 8), same(image));
  });

  test('widens the filter when shrinking', () {
    final row = grey(4, 1, (x, _) => x * 70);

    // Weights 3/7, 3/7, 1/7 from each end.
    expect(reds(resizeBilinear(row, 2, 1).rgb), [50, 160]);
  });

  test('interpolates when enlarging', () {
    final row = grey(2, 1, (x, _) => x * 100);

    expect(reds(resizeBilinear(row, 4, 1).rgb), [0, 25, 75, 100]);
  });

  test('works down columns as along rows', () {
    final column = grey(1, 4, (_, y) => y * 70);

    expect(reds(resizeBilinear(column, 1, 2).rgb), [50, 160]);
  });

  // Expected values are Pillow 13's. Rows first would give 1 1 2 1 2 1.
  test('goes down the columns first when the height shrinks far more', () {
    const levels = [0, 3, 3, 1, 0, 2, 0, 1, 0, 1, 2, 1, 3, 2, 0, 1];
    final image = grey(2, 8, (x, y) => levels[y * 2 + x]);

    final resized = resizeBilinear(image, 3, 2);

    expect(reds(resized.rgb), [1, 2, 2, 1, 1, 1]);
  });

  test('keeps a flat colour flat at any size', () {
    final flat = pixels(37, 91, (_, _) => (255, 0, 131));

    final resized = resizeBilinear(flat, 224, 10);

    for (var i = 0; i < resized.rgb.length; i += 3) {
      expect(resized.rgb.sublist(i, i + 3), [255, 0, 131]);
    }
  });

  test('rejects a size under one pixel', () {
    expect(() => resizeBilinear(checkerboard(8), 0, 8), throwsArgumentError);
  });
}
