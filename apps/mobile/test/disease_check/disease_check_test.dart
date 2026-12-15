@Tags(['disease_check'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

import 'summary.dart';
import 'wiring.dart';

// Inputs, given with --dart-define. See apps/mobile/README.md.
const _modelDir = String.fromEnvironment('MODEL_DIR');
const _packDir = String.fromEnvironment(
  'PACK_DIR',
  defaultValue: '../../knowledge_packs/build/disease',
);
const _photo = String.fromEnvironment('PHOTO');
const _crop = String.fromEnvironment('CROP');
const _topic = String.fromEnvironment('TOPIC');
const _aspect = String.fromEnvironment('ASPECT');
const _dataset = String.fromEnvironment('DATASET');

const _modelManifest = '../../ml/disease_classifier/manifest.json';
const _checkList =
    '../../ml/disease_classifier/file_lists/preprocess_check.txt';
const _outputDir = 'build/disease_check';

/// A developer check, not app UI: the real classifier, pack and both disease
/// workers connected as the app will connect them, run outside the chat.
///
/// The tag is skipped by default; `--run-skipped` also runs it without any
/// input, so a missing input skips its test here with a message instead.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  DiseaseWiring? wiring;

  setUpAll(() async {
    if (_modelDir.isEmpty) return;
    wiring = await DiseaseWiring.open(
      modelDir: _modelDir,
      packDir: _packDir,
      modelManifestPath: _modelManifest,
    );
  });

  tearDownAll(() => wiring?.close());

  /// The wiring, or null after marking the running test skipped because one of
  /// [needs] was not given.
  DiseaseWiring? need(Map<String, String> needs) {
    final missing = [
      if (_modelDir.isEmpty) 'MODEL_DIR',
      for (final MapEntry(:key, :value) in needs.entries)
        if (value.isEmpty) key,
    ];
    if (missing.isNotEmpty) {
      markTestSkipped('set ${missing.join(' and ')} to run this check');
      return null;
    }
    return wiring;
  }

  test('opens the real model and pack and registers both operations', () {
    final wiring = need({});
    if (wiring == null) return;

    final identify = wiring.registry.candidates('disease.identify');
    final lookup = wiring.registry.candidates('disease.lookup');

    expect(identify, hasLength(1));
    expect(lookup, hasLength(1));
    expect(identify.single.capabilities.requiredModels, [
      wiring.manifest.modelId,
    ]);
    expect(identify.single.capabilities.lane, ExecutionLane.vision);
    stdout.writeln(
      'model ${wiring.manifest.modelId}@${wiring.manifest.modelVersion}, '
      'preprocessing ${wiring.analyzer.preprocessingHash}',
    );
  });

  test('the analyzer covers all three crops from the pack', () async {
    final wiring = need({});
    if (wiring == null) return;

    final coverage = await wiring.analyzer.coverage();
    expect(coverage.labelsByCrop.keys.toSet(), Crop.values.toSet());
  });

  test('identifies the leaf in each photo', () async {
    final wiring = need({'PHOTO': _photo, 'CROP': _crop});
    if (wiring == null) return;

    final crop = _cropOrFail();
    for (final path in _photos(_photo)) {
      final result = await wiring.run('disease.identify', {
        'photo': ArtifactInput(await artifactForFile(path)),
        'crop': TextInput(crop.wireName),
      });
      _expectValid(result);
      expect(
        result.status,
        anyOf(TaskStatus.ok, TaskStatus.partial),
        reason: '$path: ${result.error?.code.wireName}',
      );
      await _show(
        'identify-${_fileName(path)}',
        result,
        await describeIdentify(wiring, path, result),
      );
    }
    expect(wiring.diagnostics.entries, isEmpty);
  });

  test('looks up guidance for the topic', () async {
    final wiring = need({'TOPIC': _topic, 'CROP': _crop});
    if (wiring == null) return;

    final crop = _cropOrFail();
    final result = await wiring.run('disease.lookup', {
      'topic': TextInput(_topic),
      'crop': TextInput(crop.wireName),
      if (_aspect.isNotEmpty) 'aspect': TextInput(_aspect),
    });
    _expectValid(result);
    expect(
      result.error?.code,
      anyOf(isNull, TaskErrorCode.invalidInput),
      reason: 'a topic that is unknown or ambiguous is the only failure',
    );
    await _show(
      'lookup-${_slug(_topic)}',
      result,
      await describeLookup(wiring, _topic, result),
    );
    expect(wiring.diagnostics.entries, isEmpty);
  });

  test('the PlantVillage check images give their folder\'s class', () async {
    final wiring = need({'DATASET': _dataset});
    if (wiring == null) return;

    final labels = {
      for (final label in wiring.manifest.labels) label.toLowerCase(): label,
    };
    final lines = File(_checkList)
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty && !l.startsWith('#'));
    var checked = 0;
    for (final line in lines) {
      final path = '$_dataset${Platform.pathSeparator}$line';
      if (!File(path).existsSync()) continue;
      final folder = line.split('/').first;
      final label = labels[folder.toLowerCase()];
      final expected = wiring.manifest.labelToVisualLabel[label];
      expect(expected, isNotNull, reason: 'no label for $folder');
      final subject = await wiring.knowledge.subjectForVisualLabel(expected!);
      expect(subject, isNotNull, reason: 'no subject for $expected');

      final result = await wiring.run('disease.identify', {
        'photo': ArtifactInput(await artifactForFile(path)),
        'crop': TextInput(subject!.crop.wireName),
      });
      _expectValid(result);
      final payload = result.payload! as DiseasePayload;
      expect(payload.candidates.first.visualLabel, expected, reason: line);
      checked++;
    }
    stdout.writeln('check images matching their folder: $checked');
    expect(checked, greaterThan(0), reason: 'no check image was found');
  });
}

Crop _cropOrFail() => Crop.values.firstWhere(
  (crop) => crop.wireName == _crop,
  orElse: () => throw ArgumentError(
    'CROP must be one of ${Crop.values.map((c) => c.wireName).join(', ')}',
  ),
);

/// The images at [path]: the file itself, or those in a folder, by name.
List<String> _photos(String path) {
  if (!Directory(path).existsSync()) return [path];
  final image = RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false);
  final files =
      Directory(path)
          .listSync()
          .whereType<File>()
          .map((file) => file.path)
          .where(image.hasMatch)
          .toList()
        ..sort();
  if (files.isEmpty) throw ArgumentError('no .jpg, .png or .webp in $path');
  return files;
}

/// Fails unless [result] survives a trip through JSON, which re-runs the
/// contract rules, including that every claim cites evidence in the result.
void _expectValid(TaskResult result) {
  final decoded = TaskResult.fromJson(result.toJson(), diseasePayloadDecoders);
  expect(decoded.toJson(), result.toJson());
}

/// Prints [summary] and writes it and the full result next to each other.
Future<void> _show(String name, TaskResult result, String summary) async {
  stdout.writeln('\n$summary');
  final directory = await Directory(_outputDir).create(recursive: true);
  final base = '${directory.path}${Platform.pathSeparator}$name';
  await File('$base.txt').writeAsString(summary);
  await File(
    '$base.json',
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(result.toJson()));
}

String _fileName(String path) =>
    _slug(path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.\w+$'), ''));

String _slug(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');
