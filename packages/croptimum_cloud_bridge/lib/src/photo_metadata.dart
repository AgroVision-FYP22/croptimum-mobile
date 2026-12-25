import 'dart:typed_data';

/// A photo ready to leave the phone.
typedef CleanPhoto = ({Uint8List bytes, String mime});

/// Removes metadata, which can hold the farm's GPS position, without decoding
/// the image. Anything not needed to draw the picture is dropped, including
/// bytes after the end of the image (some cameras append a second image there
/// with its own EXIF).
///
/// A JPEG taken sideways says so in its EXIF. That one value is written back in
/// a new block that holds nothing else, so the photo still arrives upright.
///
/// Throws [FormatException] for anything that is not a whole JPEG, PNG or
/// WebP, so that no photo is ever sent unstripped.
CleanPhoto stripPhotoMetadata(List<int> photo) {
  final bytes = Uint8List.fromList(photo);
  if (_startsWith(bytes, 0, const [0xff, 0xd8, 0xff])) {
    return (bytes: _jpeg(bytes), mime: 'image/jpeg');
  }
  if (_startsWith(bytes, 0, _pngSignature)) {
    return (bytes: _png(bytes), mime: 'image/png');
  }
  if (_startsWith(bytes, 0, 'RIFF'.codeUnits) &&
      _startsWith(bytes, 8, 'WEBP'.codeUnits)) {
    return (bytes: _webp(bytes), mime: 'image/webp');
  }
  throw const FormatException('not a supported image');
}

const _pngSignature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

/// PNG chunks that change how the picture looks. Text, time, EXIF and private
/// chunks are not among them.
const _pngKept = {
  'IHDR', 'PLTE', 'IDAT', 'IEND', 'tRNS', 'gAMA', 'cHRM', 'sRGB', 'iCCP', //
  'cICP', 'sBIT', 'bKGD', 'pHYs', 'hIST', 'sPLT', 'acTL', 'fcTL', 'fdAT',
};

/// WebP chunks that hold the picture; `EXIF` and `XMP ` are not among them.
const _webpKept = {'VP8 ', 'VP8L', 'VP8X', 'ALPH', 'ICCP', 'ANIM', 'ANMF'};

bool _startsWith(Uint8List bytes, int at, List<int> expected) {
  if (at + expected.length > bytes.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (bytes[at + i] != expected[i]) return false;
  }
  return true;
}

Never _broken() => throw const FormatException('damaged image');

Uint8List _jpeg(Uint8List bytes) {
  final out = BytesBuilder()..add(const [0xff, 0xd8]);
  var at = 2;
  var hasScan = false;
  var turned = false;
  while (true) {
    if (at >= bytes.length || bytes[at] != 0xff) _broken();
    // A marker may be padded with any number of extra 0xFF bytes.
    while (at < bytes.length && bytes[at] == 0xff) {
      at++;
    }
    if (at >= bytes.length) _broken();
    final marker = bytes[at++];
    if (marker == 0xd9) {
      if (!hasScan) _broken();
      out.add(const [0xff, 0xd9]);
      return out.takeBytes();
    }
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) {
      out.add([0xff, marker]);
      continue;
    }
    if (marker == 0x00 || marker == 0xd8 || at + 2 > bytes.length) _broken();
    final length = bytes[at] << 8 | bytes[at + 1];
    final end = at + length;
    if (length < 2 || end > bytes.length) _broken();
    if (_keepsSegment(bytes, marker, at + 2)) {
      out
        ..add([0xff, marker])
        ..add(Uint8List.sublistView(bytes, at, end));
    } else if (!turned && marker == 0xe1) {
      final orientation = _orientation(
        Uint8List.sublistView(bytes, at + 2, end),
      );
      if (orientation != null) {
        turned = true;
        out.add(_orientationOnly(orientation));
      }
    }
    at = end;
    if (marker == 0xda) {
      // The compressed picture runs up to the next real marker. 0xFF00 is a
      // data byte and 0xFFD0 to 0xFFD7 are restart points inside it.
      hasScan = true;
      while (at + 1 < bytes.length &&
          !(bytes[at] == 0xff &&
              bytes[at + 1] != 0x00 &&
              (bytes[at + 1] < 0xd0 || bytes[at + 1] > 0xd7))) {
        at++;
      }
      out.add(Uint8List.sublistView(bytes, end, at));
    }
  }
}

const _exifHeader = [0x45, 0x78, 0x69, 0x66, 0, 0]; // "Exif" and two zeros
const _orientationTag = 0x0112;

/// The orientation in an APP1 segment's [data] when it turns or mirrors the
/// picture (2 to 8). Null for anything else, including a damaged block: a
/// photo is not refused over it.
int? _orientation(Uint8List data) {
  if (!_startsWith(data, 0, _exifHeader)) return null;
  final tiff = ByteData.sublistView(data, _exifHeader.length);
  if (tiff.lengthInBytes < 8) return null;
  final order = switch (tiff.getUint16(0)) {
    0x4949 => Endian.little,
    0x4d4d => Endian.big,
    _ => null,
  };
  if (order == null || tiff.getUint16(2, order) != 42) return null;
  final directory = tiff.getUint32(4, order);
  if (directory + 2 > tiff.lengthInBytes) return null;
  final count = tiff.getUint16(directory, order);
  for (var i = 0; i < count; i++) {
    final entry = directory + 2 + i * 12;
    if (entry + 12 > tiff.lengthInBytes) return null;
    if (tiff.getUint16(entry, order) != _orientationTag) continue;
    final isOneShort =
        tiff.getUint16(entry + 2, order) == 3 &&
        tiff.getUint32(entry + 4, order) == 1;
    final value = tiff.getUint16(entry + 8, order);
    return isOneShort && value >= 2 && value <= 8 ? value : null;
  }
  return null;
}

/// An APP1 segment whose EXIF holds [orientation] and nothing else.
List<int> _orientationOnly(int orientation) => [
  0xff, 0xe1, 0x00, 0x22, // marker, then the length of the rest
  ..._exifHeader,
  0x4d, 0x4d, 0x00, 0x2a, 0x00, 0x00, 0x00, 0x08, // big-endian, IFD at 8
  0x00, 0x01, // one entry
  0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, // orientation, one SHORT
  0x00, orientation, 0x00, 0x00,
  0x00, 0x00, 0x00, 0x00, // no further directory
];

/// Frame and table segments, plus the JFIF header, the colour profile (APP2)
/// and Adobe's colour transform (APP14). Other application segments (EXIF,
/// XMP, maker notes) and comments go.
bool _keepsSegment(Uint8List bytes, int marker, int data) => switch (marker) {
  0xe0 => _startsWith(bytes, data, 'JFIF\u0000'.codeUnits),
  0xe2 => _startsWith(bytes, data, 'ICC_PROFILE\u0000'.codeUnits),
  0xee => _startsWith(bytes, data, 'Adobe'.codeUnits),
  _ => marker >= 0xc0 && marker <= 0xdf,
};

Uint8List _png(Uint8List bytes) {
  final view = ByteData.sublistView(bytes);
  final out = BytesBuilder()..add(_pngSignature);
  var at = _pngSignature.length;
  var first = true;
  var hasData = false;
  while (at + 12 <= bytes.length) {
    final end = at + 12 + view.getUint32(at);
    if (end > bytes.length) _broken();
    final type = String.fromCharCodes(bytes, at + 4, at + 8);
    if (first && type != 'IHDR') _broken();
    first = false;
    hasData = hasData || type == 'IDAT';
    if (_pngKept.contains(type)) {
      out.add(Uint8List.sublistView(bytes, at, end));
    }
    if (type == 'IEND') {
      if (!hasData) _broken();
      return out.takeBytes();
    }
    at = end;
  }
  _broken();
}

Uint8List _webp(Uint8List bytes) {
  if (bytes.length < 12) _broken();
  final riffEnd = 8 + ByteData.sublistView(bytes).getUint32(4, Endian.little);
  if (riffEnd > bytes.length) _broken();
  final chunks = BytesBuilder();
  var at = 12;
  var hasPicture = false;
  while (at < riffEnd) {
    if (at + 8 > riffEnd) _broken();
    final size = ByteData.sublistView(bytes).getUint32(at + 4, Endian.little);
    // Chunks are padded to an even length.
    final end = at + 8 + size + (size & 1);
    if (end > riffEnd) _broken();
    final type = String.fromCharCodes(bytes, at, at + 4);
    hasPicture = hasPicture || const {'VP8 ', 'VP8L', 'ANMF'}.contains(type);
    if (_webpKept.contains(type)) {
      final chunk = bytes.sublist(at, end);
      if (type == 'VP8X') {
        if (size < 10) _broken();
        chunk[8] &= ~0x0c; // the "has EXIF" and "has XMP" flags
      }
      chunks.add(chunk);
    }
    at = end;
  }
  if (!hasPicture) _broken();
  final header = Uint8List(12)
    ..setAll(0, 'RIFF'.codeUnits)
    ..setAll(8, 'WEBP'.codeUnits);
  ByteData.sublistView(header).setUint32(4, 4 + chunks.length, Endian.little);
  return (BytesBuilder()
        ..add(header)
        ..add(chunks.takeBytes()))
      .takeBytes();
}
