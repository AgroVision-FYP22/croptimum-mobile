import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';
import 'package:croptimum_local_ai/src/vision/bilinear_resize.dart';
import 'package:croptimum_local_ai/src/vision/preprocessor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/images.dart';

const _fixtures = 'test/fixtures/parity';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final manifest = VisionManifest.parse(
    File('../../ml/disease_classifier/manifest.json').readAsStringSync(),
  );
  final cases = (jsonDecode(
    File('$_fixtures/cases.json').readAsStringSync(),
  ) as List<Object?>).cast<Map<String, Object?>>();

  Future<Int8List> tensorOf(Uint8List bytes) async {
    final image = await const FlutterImageDecoder().decode(
      bytes,
      maxSide: 1024,
    );
    return preprocess(image, manifest.input) as Int8List;
  }

  for (final c in cases) {
    final name = c['file']! as String;
    final tolerance = c['tolerance'] as num?;
    final title = tolerance == null
        ? '$name gives exactly the Python tensor'
        : '$name stays within $tolerance levels of the Python tensor';

    test(title, () async {
      final tensor = await tensorOf(File('$_fixtures/$name').readAsBytesSync());

      if (tolerance == null) {
        expect(sha256.convert(tensor).toString(), c['sha256']);
      } else {
        final expected = Int8List.sublistView(
          Uint8List.fromList(
            gzip.decode(File('$_fixtures/$name.tensor.gz').readAsBytesSync()),
          ),
        );
        expect(meanDifference(tensor, expected), lessThanOrEqualTo(tolerance));
      }
    });
  }

  // The worst case for a downscale that aliases, too large to commit. The
  // reference is the single resize of the full photo: the same pixels Python
  // gives, as the exact cases above show for this decoder and resize.
  test('a 12 MP stripe pattern stays within 3 levels', () async {
    int wave(num phase) => (128 + 100 * math.sin(phase)).round();
    final stripes = pixels(4000, 3000, (x, y) {
      final dx = x - 2000, dy = y - 1500;
      return (
        wave(x * 2 * math.pi / 3.3),
        wave(y * 2 * math.pi / 4.7),
        wave((dx * dx + dy * dy) / 12000),
      );
    });
    final bytes = jpeg(stripes, quality: 88);
    final full = await const FlutterImageDecoder().decode(bytes, maxSide: 4000);
    final oneStep = resizeBilinear(full, 224, 224).rgb;
    final expected = Int8List.fromList([for (final v in oneStep) v - 128]);

    final difference = meanDifference(await tensorOf(bytes), expected);

    expect(difference, lessThanOrEqualTo(3));
  });
}

double meanDifference(Int8List actual, Int8List expected) {
  expect(actual, hasLength(expected.length));
  var sum = 0;
  for (var i = 0; i < actual.length; i++) {
    sum += (actual[i] - expected[i]).abs();
  }
  return sum / actual.length;
}
