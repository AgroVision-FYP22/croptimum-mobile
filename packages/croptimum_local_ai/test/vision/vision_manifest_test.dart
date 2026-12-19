import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/manifests.dart';

Matcher failsAt(String path) =>
    throwsA(isA<DecodeException>().having((error) => error.path, 'path', path));

void main() {
  test('reads the classifier manifest in the repository', () {
    final manifest = VisionManifest.parse(
      File('../../ml/disease_classifier/manifest.json').readAsStringSync(),
    );

    expect(manifest.labels, hasLength(38));
    expect(manifest.labelToVisualLabel, hasLength(15));
    expect(manifest.input.width, 224);
    expect(manifest.input.dtype, TensorDtype.int8);
    expect(manifest.output.activation, OutputActivation.logits);
    expect(manifest.modelFile.file, 'disease_int8.tflite');
    expect(manifest.calibrated, isFalse);
    expect(
      manifest.preprocessingHash,
      '5bc22671247f7a2b4b636651fb1dc3367a7da314643ed8d6c21b376a759a3fb2',
    );
  });

  test('rejects text that is not JSON', () {
    expect(() => VisionManifest.parse('{'), failsAt(r'$'));
  });

  for (final key in manifestJson().keys) {
    test('rejects a manifest without $key', () {
      final json = manifestJson(edit: (json) => json.remove(key));
      expect(() => VisionManifest.fromJson(json), failsAt('\$.$key'));
    });
  }

  test('rejects an unknown field', () {
    final json = manifestJson(edit: (json) => json['extra'] = 1);
    expect(() => VisionManifest.fromJson(json), failsAt(r'$.extra'));
  });

  test('rejects a preprocessing hash that does not match the input', () {
    final json = manifestJson(
      edit: (json) => (json['input']! as Map)['width'] = 3,
    );
    expect(
      () => VisionManifest.fromJson(json),
      failsAt(r'$.preprocessingHash'),
    );
  });

  for (final (key, value) in [
    ('colourOrder', 'bgr'),
    ('resize', 'bicubic'),
    ('antialias', false),
    ('crop', 'centre'),
    ('dtype', 'uint8'),
    ('scale', 0.0),
    ('zeroPoint', 200),
    ('std', [1, 0, 1]),
    ('mean', [0, 0]),
    ('channels', 1),
  ]) {
    test('rejects input $key of $value', () {
      final json = manifestJson(input: {key: value});
      expect(() => VisionManifest.fromJson(json), failsAt('\$.input.$key'));
    });
  }

  test('rejects an unknown activation', () {
    final json = manifestJson(output: {'activation': 'sigmoid'});
    expect(
      () => VisionManifest.fromJson(json),
      failsAt(r'$.output.activation'),
    );
  });

  test('rejects repeated labels', () {
    final json = manifestJson(
      edit: (json) => (json['labels']! as List).add('Apple___scab'),
    );
    expect(() => VisionManifest.fromJson(json), failsAt(r'$.labels'));
  });

  test('rejects a mapped label that the model does not output', () {
    final json = manifestJson(
      edit: (json) => (json['labelToVisualLabel']! as Map)['Missing'] = 'x',
    );
    expect(
      () => VisionManifest.fromJson(json),
      failsAt(r'$.labelToVisualLabel'),
    );
  });

  test('rejects two labels mapped to one visual label', () {
    final json = manifestJson(
      edit: (json) => (json['labelToVisualLabel']! as Map)['Apple___scab'] =
          'Tomato___healthy',
    );
    expect(
      () => VisionManifest.fromJson(json),
      failsAt(r'$.labelToVisualLabel'),
    );
  });

  test('rejects files without the input type', () {
    final json = manifestJson(input: {'dtype': 'float32'});
    expect(() => VisionManifest.fromJson(json), failsAt(r'$.files'));
  });

  test('a model file matches only its own bytes', () {
    final content = Uint8List.fromList(utf8.encode('weights'));
    final manifest = VisionManifest.fromJson(
      manifestJson(
        modelSha: sha256.convert(content).toString(),
        modelBytes: content.length,
      ),
    );

    expect(manifest.modelFile.matches(content), isTrue);
    expect(
      manifest.modelFile.matches(Uint8List.fromList(utf8.encode('weighty'))),
      isFalse,
    );
    expect(manifest.modelFile.matches(Uint8List(0)), isFalse);
  });
}
