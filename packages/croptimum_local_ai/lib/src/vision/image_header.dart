import 'dart:typed_data';

/// Type and size of an image, read from its header.
final class ImageHeader {
  /// Creates a header of one supported type.
  const ImageHeader(this.mime, this.width, this.height);

  /// Media type the bytes really are.
  final String mime;

  /// Stored width, before any EXIF rotation.
  final int width;

  /// Stored height, before any EXIF rotation.
  final int height;
}

/// Reads a JPEG, PNG or WebP header without decoding the pixels. Returns null
/// for other bytes and for truncated headers.
ImageHeader? readImageHeader(Uint8List bytes) {
  final header = _jpeg(bytes) ?? _png(bytes) ?? _webp(bytes);
  if (header == null || header.width < 1 || header.height < 1) return null;
  return header;
}

bool _has(Uint8List bytes, int at, List<int> expected) {
  if (bytes.length < at + expected.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (bytes[at + i] != expected[i]) return false;
  }
  return true;
}

int _bigEndian(Uint8List bytes, int at, int length) {
  var value = 0;
  for (var i = 0; i < length; i++) {
    value = value << 8 | bytes[at + i];
  }
  return value;
}

int _littleEndian(Uint8List bytes, int at, int length) {
  var value = 0;
  for (var i = length - 1; i >= 0; i--) {
    value = value << 8 | bytes[at + i];
  }
  return value;
}

ImageHeader? _jpeg(Uint8List bytes) {
  if (!_has(bytes, 0, const [0xFF, 0xD8])) return null;
  var at = 2;
  while (at + 1 < bytes.length) {
    if (bytes[at] != 0xFF) return null;
    final marker = bytes[at + 1];
    if (marker == 0xFF) {
      at++; // Fill byte.
      continue;
    }
    at += 2;
    // Markers without a length.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
    // End of image, or scan data before any frame header.
    if (marker == 0xD9 || marker == 0xDA) return null;
    if (at + 2 > bytes.length) return null;
    final length = _bigEndian(bytes, at, 2);
    final isFrame =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isFrame) {
      if (at + 7 > bytes.length) return null;
      return ImageHeader(
        'image/jpeg',
        _bigEndian(bytes, at + 5, 2),
        _bigEndian(bytes, at + 3, 2),
      );
    }
    if (length < 2) return null;
    at += length;
  }
  return null;
}

ImageHeader? _png(Uint8List bytes) {
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  const ihdr = [0x49, 0x48, 0x44, 0x52];
  if (!_has(bytes, 0, signature) || !_has(bytes, 12, ihdr)) return null;
  if (bytes.length < 24) return null;
  return ImageHeader(
    'image/png',
    _bigEndian(bytes, 16, 4),
    _bigEndian(bytes, 20, 4),
  );
}

ImageHeader? _webp(Uint8List bytes) {
  const riff = [0x52, 0x49, 0x46, 0x46];
  const webp = [0x57, 0x45, 0x42, 0x50];
  if (!_has(bytes, 0, riff) || !_has(bytes, 8, webp) || bytes.length < 30) {
    return null;
  }
  switch (String.fromCharCodes(bytes, 12, 16)) {
    case 'VP8 ': // Lossy.
      if (!_has(bytes, 23, const [0x9D, 0x01, 0x2A])) return null;
      return ImageHeader(
        'image/webp',
        _littleEndian(bytes, 26, 2) & 0x3FFF,
        _littleEndian(bytes, 28, 2) & 0x3FFF,
      );
    case 'VP8L': // Lossless.
      if (bytes[20] != 0x2F) return null;
      final packed = _littleEndian(bytes, 21, 4);
      return ImageHeader(
        'image/webp',
        (packed & 0x3FFF) + 1,
        (packed >> 14 & 0x3FFF) + 1,
      );
    case 'VP8X': // Extended.
      return ImageHeader(
        'image/webp',
        _littleEndian(bytes, 24, 3) + 1,
        _littleEndian(bytes, 27, 3) + 1,
      );
    default:
      return null;
  }
}
