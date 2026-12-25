import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_cloud_bridge/src/photo_metadata.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'support.dart';

const gps = 'GPS 7.29061 80.63372';

List<int> segment(int marker, String data) => [
  0xff,
  marker,
  (data.length + 2) >> 8,
  (data.length + 2) & 0xff,
  ...latin1.encode(data),
];

// Entropy data with a stuffed 0xFF and a restart marker inside it.
const scan = [0x11, 0xff, 0x00, 0x22, 0xff, 0xd0, 0x33];

Uint8List jpeg({bool withMetadata = true}) => Uint8List.fromList([
  0xff, 0xd8,
  ...segment(0xe0, 'JFIF\u0000ab'),
  if (withMetadata) ...segment(0xe1, 'Exif\u0000\u0000$gps'),
  if (withMetadata) ...segment(0xe1, 'http://ns.adobe.com/xap/1.0/ $gps'),
  ...segment(0xe2, 'ICC_PROFILE\u0000profile'),
  if (withMetadata) ...segment(0xe2, 'MPF\u0000second image'),
  if (withMetadata) ...segment(0xed, 'Photoshop $gps'),
  ...segment(0xee, 'Adobe\u0000'),
  if (withMetadata) ...segment(0xfe, gps),
  ...segment(0xdb, 'table'),
  ...segment(0xc0, 'frame'),
  ...segment(0xda, 'sos'),
  ...scan,
  0xff, 0xd9,
  // A second image with its own EXIF, as some cameras append.
  if (withMetadata) ...[0xff, 0xd8, ...segment(0xe1, gps), 0xff, 0xd9],
]);

List<int> chunk(String type, String data) => [
  ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
  ...latin1.encode(type),
  ...latin1.encode(data),
  1, 2, 3, 4, // the checksum, which is copied and not checked
];

Uint8List png({bool withMetadata = true}) => Uint8List.fromList([
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  ...chunk('IHDR', 'header'),
  if (withMetadata) ...chunk('eXIf', gps),
  if (withMetadata) ...chunk('tEXt', gps),
  if (withMetadata) ...chunk('zTXt', gps),
  if (withMetadata) ...chunk('iTXt', gps),
  if (withMetadata) ...chunk('tIME', 'when'),
  ...chunk('IDAT', 'pixels'),
  ...chunk('IEND', ''),
  if (withMetadata) ...latin1.encode(gps),
]);

List<int> riffChunk(String type, List<int> data) => [
  ...latin1.encode(type),
  ...(ByteData(
    4,
  )..setUint32(0, data.length, Endian.little)).buffer.asUint8List(),
  ...data,
  if (data.length.isOdd) 0,
];

Uint8List webp({bool withMetadata = true}) {
  final chunks = [
    ...riffChunk('VP8X', [
      withMetadata ? 0x2c : 0x20,
      0,
      0,
      0,
      9,
      0,
      0,
      9,
      0,
      0,
    ]),
    ...riffChunk('VP8 ', latin1.encode('pixels!')),
    if (withMetadata) ...riffChunk('EXIF', latin1.encode(gps)),
    if (withMetadata) ...riffChunk('XMP ', latin1.encode(gps)),
  ];
  return Uint8List.fromList([
    ...latin1.encode('RIFF'),
    ...(ByteData(
      4,
    )..setUint32(0, chunks.length + 4, Endian.little)).buffer.asUint8List(),
    ...latin1.encode('WEBP'),
    ...chunks,
  ]);
}

void main() {
  final inputs = {
    'photo': const TypedValue(
      type: ValueType('Photo'),
      value: '/private/farm/leaf.jpg',
    ),
  };

  Future<(FakeTransport, TaskOutcome)> send(Uint8List? photo) async {
    final transport = FakeTransport([(_) => reply('', status: 503)]);
    final outcome = await runner(
      transport,
      photos: (_) async => photo,
    ).run(task(op: 'pest.identify', inputs: inputs));
    return (transport, outcome);
  }

  for (final (name, photo, clean, mime) in [
    ('JPEG', jpeg(), jpeg(withMetadata: false), 'image/jpeg'),
    ('PNG', png(), png(withMetadata: false), 'image/png'),
    ('WebP', webp(), webp(withMetadata: false), 'image/webp'),
  ]) {
    test('a $name photo is sent without metadata', () async {
      final (transport, _) = await send(photo);
      final sent = transport.sent.single;
      final body = latin1.decode(sent.body);
      final boundary = sent.headers['content-type']!.split('boundary=').last;
      expect(boundary.length, lessThanOrEqualTo(70));

      final parts = body.split('--$boundary');
      expect(parts, hasLength(4));
      expect(parts.last, '--\r\n');
      expect(parts[1], contains('name="request"'));
      final request = jsonDecode(
        parts[1].split('\r\n\r\n')[1].trim(),
      ) as Map<String, Object?>;
      final ref = ((request['inputs'] as Map)['photo'] as Map)['value'] as Map;

      expect(parts[2], contains('Content-Type: $mime\r\n'));
      expect(parts[2], contains('filename="photo-1"'));
      final start = parts[2].indexOf('\r\n\r\n') + 4;
      final file = latin1.encode(
        parts[2].substring(start, parts[2].length - 2),
      );
      expect(file, clean);
      expect(ref, {
        'id': 'photo-1',
        'sha256': bytesDigest(file),
        'mime': mime,
        'bytes': file.length,
      });
      expect(body, isNot(contains('GPS')));
      expect(body, isNot(contains('/private/farm')));
    });
  }

  List<int> exif(int orientation, Endian order) {
    final tiff = ByteData(8 + 2 + 2 * 12 + 4)
      ..setUint16(0, order == Endian.little ? 0x4949 : 0x4d4d)
      ..setUint16(2, 42, order)
      ..setUint32(4, 8, order)
      ..setUint16(8, 2, order)
      // A GPS pointer first, then the orientation.
      ..setUint16(10, 0x8825, order)
      ..setUint16(22, 0x0112, order)
      ..setUint16(24, 3, order)
      ..setUint32(26, 1, order)
      ..setUint16(30, orientation, order);
    return segment(
      0xe1,
      'Exif\u0000\u0000${latin1.decode(tiff.buffer.asUint8List())}$gps',
    );
  }

  Uint8List photoWith(List<int> app1) {
    final plain = jpeg(withMetadata: false);
    return Uint8List.fromList([0xff, 0xd8, ...app1, ...plain.skip(2)]);
  }

  for (final order in [Endian.little, Endian.big]) {
    test('orientation alone survives ($order)', () {
      final clean = stripPhotoMetadata(photoWith(exif(6, order))).bytes;
      expect(latin1.decode(clean), isNot(contains('GPS')));
      // Stripping the result again finds the orientation in what was written.
      expect(stripPhotoMetadata(clean).bytes, clean);
      final at = latin1.decode(clean).indexOf('Exif');
      final tiff = ByteData.sublistView(clean, at + 6);
      expect(tiff.getUint16(8), 1, reason: 'one entry');
      expect(tiff.getUint16(10), 0x0112);
      expect(tiff.getUint16(18), 6);
      expect(clean.length, photoWith(const []).length + 36);
    });
  }

  test('a normal or unreadable orientation writes nothing', () {
    for (final app1 in [
      exif(1, Endian.big),
      exif(9, Endian.big),
      segment(0xe1, 'Exif\u0000\u0000'),
      segment(0xe1, 'Exif\u0000\u0000XXjunk that is not TIFF'),
      segment(0xe1, 'Exif\u0000\u0000MM\u0000*\u00ff\u00ff\u00ff\u00ff'),
      segment(
        0xe1,
        'Exif\u0000\u0000MM\u0000*\u0000\u0000\u0000\u0008\u0000\u0009',
      ),
    ]) {
      expect(stripPhotoMetadata(photoWith(app1)).bytes, photoWith(const []));
    }
  });

  test('a photo that cannot be sent safely is refused', () async {
    final bad = <Uint8List?>[
      null,
      ascii8('GIF89a'),
      Uint8List.sublistView(jpeg(withMetadata: false), 0, 30),
      Uint8List.sublistView(png(), 0, 30),
      Uint8List.sublistView(webp(), 0, 30),
      Uint8List.fromList([
        0xff, 0xd8,
        ...segment(0xda, 'sos'),
        ...List.filled(5 * 1024 * 1024, 1),
        0xff, 0xd9, //
      ]),
    ];
    for (final photo in bad) {
      final (transport, outcome) = await send(photo);
      expect(outcome.failure!.code, TaskFailureCode.invalidInput);
      expect(outcome.failure!.safeDetail, isNot(contains('farm')));
      expect(transport.sent, isEmpty);
    }
  });
}
