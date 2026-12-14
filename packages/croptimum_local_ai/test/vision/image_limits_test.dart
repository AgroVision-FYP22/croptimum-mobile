import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/src/vision/image_limits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts the three image types up to 5 MiB', () {
    for (final mime in ['image/jpeg', 'image/png', 'image/webp']) {
      expect(ImageLimits.checkDeclared(mime, 5 * 1024 * 1024), isNull);
    }
  });

  test('rejects another media type', () {
    expect(
      ImageLimits.checkDeclared('image/gif', 10),
      ImageIssue.unsupportedType,
    );
  });

  test('rejects a file over 5 MiB', () {
    expect(
      ImageLimits.checkDeclared('image/png', 5 * 1024 * 1024 + 1),
      ImageIssue.tooLarge,
    );
  });

  test('accepts 20 megapixels and a 64 pixel side', () {
    expect(ImageLimits.checkDimensions(5000, 4000), isNull);
    expect(ImageLimits.checkDimensions(64, 64), isNull);
  });

  test('rejects more than 20 megapixels', () {
    expect(ImageLimits.checkDimensions(5001, 4000), ImageIssue.tooLarge);
  });

  test('rejects sides whose product overflows', () {
    expect(
      ImageLimits.checkDimensions(0xC0000000, 0xC0000000),
      ImageIssue.tooLarge,
    );
    expect(
      ImageLimits.checkDimensions(0xFFFFFFFF, 0xFFFFFFFF),
      ImageIssue.tooLarge,
    );
  });

  test('rejects a side under 64 pixels', () {
    expect(ImageLimits.checkDimensions(63, 900), ImageIssue.tooSmall);
    expect(ImageLimits.checkDimensions(900, 63), ImageIssue.tooSmall);
  });
}
