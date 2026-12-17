import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/images.dart';

const _a = (220, 30, 30);
const _b = (30, 200, 30);
const _c = (30, 30, 210);
const _d = (230, 230, 40);

/// The colour names at the four quadrant centres: top row, then bottom row.
String quadrants(DecodedImage image) {
  String at(int x, int y) {
    final i = (y * image.width + x) * 3;
    int distance(Rgb colour) =>
        (image.rgb[i] - colour.$1).abs() +
        (image.rgb[i + 1] - colour.$2).abs() +
        (image.rgb[i + 2] - colour.$3).abs();
    final named = {'a': _a, 'b': _b, 'c': _c, 'd': _d};
    return named.keys.reduce(
      (x, y) => distance(named[x]!) <= distance(named[y]!) ? x : y,
    );
  }

  final left = image.width ~/ 4, right = image.width * 3 ~/ 4;
  final top = image.height ~/ 4, bottom = image.height * 3 ~/ 4;
  return at(left, top) + at(right, top) + at(left, bottom) + at(right, bottom);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const decoder = FlutterImageDecoder();

  final source = pixels(
    160,
    96,
    (x, y) => y < 48 ? (x < 80 ? _a : _b) : (x < 80 ? _c : _d),
  );

  Future<DecodedImage> decode(Uint8List bytes) =>
      decoder.decode(bytes, maxSide: 1024);

  // What each EXIF orientation shows, and whether it turns the sides.
  const upright = {
    1: ('abcd', false),
    2: ('badc', false),
    3: ('dcba', false),
    4: ('cdab', false),
    5: ('acbd', true),
    6: ('cadb', true),
    7: ('dbca', true),
    8: ('bdac', true),
  };
  for (final MapEntry(key: orientation, value: (colours, turned))
      in upright.entries) {
    test('applies EXIF orientation $orientation', () async {
      final image = await decode(withOrientation(jpeg(source), orientation));

      expect((image.width, image.height), turned ? (96, 160) : (160, 96));
      expect(quadrants(image), colours);
    });
  }

  for (final (width, height, expected) in [
    (1500, 1000, (1024, 682)),
    (1000, 1500, (683, 1024)),
    (1024, 500, (1024, 500)),
    (80, 70, (80, 70)),
  ]) {
    test('decodes $width×$height to $expected', () async {
      final image = await decode(png(grey(width, height, (_, _) => 90)));

      expect((image.width, image.height), expected);
    });
  }

  test('bounds a large rotated photo on its upright sides', () async {
    final large = jpeg(grey(1500, 1000, (_, _) => 90), quality: 80);

    final image = await decode(withOrientation(large, 6));

    expect((image.width, image.height), (683, 1024));
  });

  // Pillow keeps the colour hidden under transparent pixels; the engine does
  // not. Camera photos have no transparency.
  test('gives black where a pixel is fully transparent', () async {
    final clear = img.Image(width: 80, height: 80, numChannels: 4)
      ..clear(img.ColorRgba8(200, 100, 50, 0));

    final image = await decode(img.encodePng(clear));

    expect(image.rgb.toSet(), {0});
  });

  for (final (name, bytes) in [
    ('empty bytes', Uint8List(0)),
    ('random bytes', Uint8List.fromList(List.filled(200, 7))),
    ('a bare header', Uint8List.fromList(png(source).sublist(0, 33))),
  ]) {
    test('reports $name as undecodable', () {
      expect(decode(bytes), throwsA(isA<ImageDecodeException>()));
    });
  }
}
