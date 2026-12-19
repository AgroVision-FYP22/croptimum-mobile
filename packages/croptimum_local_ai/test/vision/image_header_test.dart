import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_local_ai/src/vision/image_header.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/images.dart';

Uint8List fixture(String name) =>
    File('test/fixtures/parity/$name').readAsBytesSync();

void expectHeader(Uint8List bytes, String mime, int width, int height) {
  final header = readImageHeader(bytes);
  expect(header, isNotNull);
  expect((header!.mime, header.width, header.height), (mime, width, height));
}

void main() {
  test('reads PNG, JPEG and both WebP codings', () {
    expectHeader(fixture('down.png'), 'image/png', 320, 240);
    expectHeader(fixture('photo.jpg'), 'image/jpeg', 640, 480);
    expectHeader(fixture('lossy.webp'), 'image/webp', 480, 360);
    expectHeader(fixture('lossless.webp'), 'image/webp', 300, 260);
  });

  test('reads an extended WebP header', () {
    final bytes = Uint8List.fromList([
      ...'RIFF'.codeUnits, 30, 0, 0, 0, ...'WEBPVP8X'.codeUnits, //
      10, 0, 0, 0, 0, 0, 0, 0, // Chunk size and flags.
      0x8F, 0x13, 0x00, // 5008 - 1.
      0x9F, 0x0F, 0x00, // 4000 - 1.
    ]);
    expectHeader(bytes, 'image/webp', 5008, 4000);
  });

  test('gives the stored size of a rotated photo', () {
    expectHeader(fixture('rotated.jpg'), 'image/jpeg', 640, 400);
  });

  test('gives nothing for other or truncated bytes, without throwing', () {
    expect(readImageHeader(Uint8List.fromList('GIF89a'.codeUnits)), isNull);
    expect(readImageHeader(Uint8List(0)), isNull);
    for (final name in ['down.png', 'photo.jpg', 'lossy.webp']) {
      final bytes = fixture(name);
      for (var length = 0; length < 24; length++) {
        expect(readImageHeader(bytes.sublist(0, length)), isNull);
      }
    }
  });

  test('gives nothing for a zero size', () {
    final bytes = png(grey(1, 1, (_, _) => 0));
    bytes.fillRange(16, 20, 0);
    expect(readImageHeader(bytes), isNull);
  });

  test('gives nothing for a JPEG with no frame header', () {
    final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02]);
    expect(readImageHeader(bytes), isNull);
  });
}
