@Tags(['model'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';
import 'package:croptimum_local_ai/src/vision/postprocess.dart';
import 'package:croptimum_local_ai/src/vision/preprocessor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_vision_parts.dart';
import '../support/images.dart';

/// The real int8 model against Python on real images. The package README says
/// how to make the references and set the variables.
String _required(String name) =>
    Platform.environment[name] ?? (throw StateError('set $name'));

Crop _cropOf(String visualLabel) => switch (visualLabel.split('___').first) {
  'Tomato' => Crop.tomato,
  'Potato' => Crop.potato,
  _ => Crop.capsicum,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late final VisionManifest manifest;
  late final LiteRtInferenceEngine engine;
  late final Map<String, Crop> crops;
  late final String dataset;
  late final String parity;
  late final Map<String, Object?> references;

  setUpAll(() {
    manifest = VisionManifest.parse(
      File('../../ml/disease_classifier/manifest.json').readAsStringSync(),
    );
    final model = _required('CROPTIMUM_MODEL');
    engine = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () => File(model).readAsBytes(),
    );
    crops = {
      for (final label in manifest.labelToVisualLabel.values)
        label: _cropOf(label),
    };
    dataset = _required('CROPTIMUM_DATASET_ROOT');
    parity = _required('CROPTIMUM_PARITY_DIR');
    references = jsonDecode(
      File('$parity/real.json').readAsStringSync(),
    ) as Map<String, Object?>;
  });

  tearDownAll(() => engine.close());

  List<Map<String, Object?>> group(String name) =>
      (references[name]! as List<Object?>).cast<Map<String, Object?>>();

  Future<Int8List> tensorOf(String path) async {
    final image = await const FlutterImageDecoder().decode(
      File(path).readAsBytesSync(),
      maxSide: 1024,
    );
    return preprocess(image, manifest.input) as Int8List;
  }

  /// The top visual label when only [crop] is scored.
  String top(List<num> logits, Crop crop) => scoreLabels(
    [for (final v in logits) v.toDouble()],
    manifest.output,
    {
      for (final (index, label) in manifest.labels.indexed)
        if (crops[manifest.labelToVisualLabel[label]] == crop)
          index: manifest.labelToVisualLabel[label]!,
    },
  ).first.visualLabel;

  test('refuses an input of the wrong size', () async {
    await expectLater(
      engine.run(Int8List(12)),
      throwsA(
        isA<PortException>().having(
          (e) => e.code,
          'code',
          PortErrorCode.corrupt,
        ),
      ),
    );
  });

  test('close waits for a running inference', () async {
    final other = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () => File(_required('CROPTIMUM_MODEL')).readAsBytes(),
    );
    var answered = false;
    final running = other
        .run(Int8List(224 * 224 * 3))
        .then((raw) => answered = raw.length == manifest.labels.length);

    await other.close();

    expect(answered, isTrue);
    await running;
  });

  test('check images give the Python tensors and outputs', () async {
    for (final reference in group('check')) {
      final path = reference['path']! as String;
      final tensor = await tensorOf('$dataset/$path');

      expect(
        sha256.convert(tensor).toString(),
        reference['sha256'],
        reason: path,
      );
      expect(await engine.run(tensor), reference['logits'], reason: path);
    }
  });

  test('large photos stay within 2 levels and keep their answer', () async {
    var worst = 0.0;
    for (final reference in group('large')) {
      final file = reference['file']! as String;
      final tensor = await tensorOf('$parity/$file');
      final expected = Int8List.sublistView(
        Uint8List.fromList(
          gzip.decode(File('$parity/$file.tensor.gz').readAsBytesSync()),
        ),
      );
      var sum = 0;
      for (var i = 0; i < tensor.length; i++) {
        sum += (tensor[i] - expected[i]).abs();
      }
      final difference = sum / tensor.length;
      if (difference > worst) worst = difference;
      final logits = (reference['logits']! as List<Object?>).cast<int>();
      final crop = _cropOf(
        group('check')[int.parse(file.substring(5, 7))]['path']! as String,
      );

      expect(difference, lessThanOrEqualTo(2), reason: file);
      expect(
        top(await engine.run(tensor), crop),
        top(logits, crop),
        reason: file,
      );
    }
    printOnFailure('worst mean difference: $worst');
    stdout.writeln('large: worst mean difference $worst levels');
  });

  test('every holdout image gets the answer Python gets', () async {
    final holdout = group('holdout');
    var identical = 0;
    var agreed = 0;
    var correct = 0;
    for (final reference in holdout) {
      final path = reference['path']! as String;
      final label = path.split('/').first;
      final raw = await engine.run(await tensorOf('$dataset/$path'));
      final logits = (reference['logits']! as List<Object?>).cast<int>();
      if (raw.join(',') == logits.map((v) => v.toDouble()).join(',')) {
        identical++;
      }
      final answer = top(raw, _cropOf(label));
      if (answer == top(logits, _cropOf(label))) agreed++;
      if (answer == label) correct++;
    }
    stdout.writeln(
      'holdout: ${holdout.length} images, outputs identical $identical, '
      'same masked top-1 $agreed, matching the folder label $correct',
    );

    expect(agreed, holdout.length);
  });

  test('the analyzer assesses and classifies real photos', () async {
    final store = FakeArtifactStore(Uint8List(0));
    final analyzer = TfliteLeafImageAnalyzer(
      manifest: manifest,
      cropByVisualLabel: crops,
      store: store,
      decoder: const FlutterImageDecoder(),
      // The group's engine stays open for the other tests.
      engine: engine,
    );
    final quality = <String, int>{};
    for (final reference in group('check')) {
      final path = reference['path']! as String;
      final crop = _cropOf(path);
      store.bytes = File('$dataset/$path').readAsBytesSync();
      final photo = refFor(store.bytes, mime: 'image/jpeg');
      const timeout = Duration(seconds: 30);

      final assessment = await analyzer.assess(photo, timeout: timeout);
      final scores = await analyzer.classify(photo, crop, timeout: timeout);

      final key = [
        assessment.quality.wireName,
        for (final issue in assessment.reasons) issue.wireName,
      ].join(' ');
      quality[key] = (quality[key] ?? 0) + 1;
      final logits = (reference['logits']! as List<Object?>).cast<int>();
      expect(scores.first.visualLabel, top(logits, crop), reason: path);
    }
    stdout.writeln('quality of the check images: $quality');
  });
}
