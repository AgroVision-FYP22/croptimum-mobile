import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

typedef Rgb = (int, int, int);

/// An image whose pixel at (x, y) is `colour(x, y)`.
DecodedImage pixels(int width, int height, Rgb Function(int x, int y) colour) {
  final rgb = Uint8List(width * height * 3);
  var at = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final (r, g, b) = colour(x, y);
      rgb[at++] = r;
      rgb[at++] = g;
      rgb[at++] = b;
    }
  }
  return DecodedImage(rgb: rgb, width: width, height: height);
}

DecodedImage grey(int width, int height, int Function(int x, int y) level) =>
    pixels(width, height, (x, y) {
      final value = level(x, y);
      return (value, value, value);
    });

/// Sharp, mid-grey on average.
DecodedImage checkerboard(int size, {int square = 32}) =>
    grey(size, size, (x, y) => (x ~/ square + y ~/ square).isEven ? 30 : 230);

img.Image toImage(DecodedImage source) => img.Image.fromBytes(
  width: source.width,
  height: source.height,
  bytes: source.rgb.buffer,
  numChannels: 3,
);

Uint8List png(DecodedImage source) => img.encodePng(toImage(source));

Uint8List jpeg(DecodedImage source, {int quality = 95}) =>
    img.encodeJpg(toImage(source), quality: quality);

/// [jpegBytes] with an EXIF segment holding only the orientation tag.
Uint8List withOrientation(Uint8List jpegBytes, int orientation) {
  final segment = [
    0xFF, 0xE1, 0x00, 0x22, // APP1, 34 bytes.
    0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // "Exif".
    0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, // TIFF, big-endian.
    0x00, 0x01, // One entry.
    0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, // Orientation, short.
    0x00, orientation, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, // No next directory.
  ];
  return Uint8List.fromList([
    ...jpegBytes.sublist(0, 2),
    ...segment,
    ...jpegBytes.sublist(2),
  ]);
}

ArtifactRef refFor(
  Uint8List bytes, {
  String mime = 'image/png',
  String? sha,
  int? length,
}) => ArtifactRef(
  id: 'photo-1',
  sha256: sha ?? sha256.convert(bytes).toString(),
  mime: mime,
  bytes: length ?? bytes.length,
);
