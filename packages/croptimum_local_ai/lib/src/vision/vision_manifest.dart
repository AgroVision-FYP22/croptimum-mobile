import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:crypto/crypto.dart';

/// Number type of a model tensor.
enum TensorDtype {
  /// Quantised to signed bytes.
  int8,

  /// Plain floating point.
  float32,
}

/// What a model's output values are.
enum OutputActivation {
  /// Values before softmax.
  logits,

  /// Probabilities.
  softmax,
}

/// How a photo becomes the input tensor.
final class InputSpec {
  InputSpec._({
    required this.width,
    required this.height,
    required this.dtype,
    required this.scale,
    required this.zeroPoint,
    required this.mean,
    required this.std,
  });

  /// Width the photo is resized to.
  final int width;

  /// Height the photo is resized to.
  final int height;

  /// Number type of the tensor.
  final TensorDtype dtype;

  /// Quantisation step.
  final double scale;

  /// Quantised value of zero.
  final int zeroPoint;

  /// Subtracted from each channel, red first.
  final List<double> mean;

  /// Divides each channel, red first.
  final List<double> std;
}

/// How to read the output tensor.
final class OutputSpec {
  OutputSpec._({
    required this.dtype,
    required this.scale,
    required this.zeroPoint,
    required this.activation,
  });

  /// Number type of the tensor.
  final TensorDtype dtype;

  /// Quantisation step.
  final double scale;

  /// Quantised value of zero.
  final int zeroPoint;

  /// What the values are.
  final OutputActivation activation;
}

/// One converted model file.
final class ModelFile {
  ModelFile._({
    required this.variant,
    required this.file,
    required this.bytes,
    required this.sha256Hex,
  });

  /// `int8` or `float32`.
  final String variant;

  /// File name.
  final String file;

  /// Size in bytes.
  final int bytes;

  /// Lowercase hexadecimal SHA-256 of the file.
  final String sha256Hex;

  /// Whether [content] is this file.
  bool matches(Uint8List content) =>
      content.length == bytes &&
      sha256.convert(content).toString() == sha256Hex;
}

/// The description of a converted classifier that the conversion wrote
/// (`ml/disease_classifier/manifest.json`).
final class VisionManifest {
  VisionManifest._({
    required this.modelId,
    required this.modelVersion,
    required this.files,
    required this.input,
    required this.output,
    required this.labels,
    required this.labelToVisualLabel,
    required this.preprocessingHash,
    required this.calibrated,
  });

  /// Decodes the manifest file's text. Throws [DecodeException] if it is not a
  /// manifest this runtime can follow exactly.
  static VisionManifest parse(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw DecodeException(r'$', 'not JSON');
    }
    return fromJson(json);
  }

  /// Decodes a manifest found at [path].
  static VisionManifest fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final modelId = r.requireString('modelId');
    final modelVersion = r.requireString('modelVersion');
    // Provenance, not read at run time.
    for (final key in ['source', 'labelMapSource']) {
      if (r.requireValue(key) is! Map) r.fail(key, 'expected an object');
    }
    final files = r.requireList(
      'files',
      (item, at) => _file(item, at),
      minItems: 1,
      maxItems: 8,
    );
    final inputJson = r.requireValue('input');
    final input = _input(inputJson, r.pathOf('input'));
    final output = r.requireObject('output', _output);
    final labels = r.requireList(
      'labels',
      (item, at) => JsonReader.asString(item, at, maxLength: _maxLabel),
      minItems: 1,
      maxItems: _maxLabels,
    );
    final mapping = r.requireMap(
      'labelToVisualLabel',
      (value, at) => JsonReader.asString(value, at, maxLength: _maxLabel),
      keyPattern: _labelPattern,
      maxEntries: _maxLabels,
    );
    final hash = r.requireString('preprocessingHash', pattern: _sha256Pattern);
    final calibrated = r.requireBool('calibrated');
    r.done();

    if (labels.toSet().length != labels.length) {
      r.fail('labels', 'must not repeat');
    }
    if (mapping.keys.any((label) => !labels.contains(label))) {
      r.fail('labelToVisualLabel', 'maps a label that is not in labels');
    }
    if (mapping.values.toSet().length != mapping.length) {
      r.fail('labelToVisualLabel', 'maps two labels to one visual label');
    }
    if (files.map((file) => file.variant).toSet().length != files.length) {
      r.fail('files', 'must not repeat a variant');
    }
    if (!files.any((file) => file.variant == input.dtype.name)) {
      r.fail('files', 'has no ${input.dtype.name} model');
    }
    if (hash != _hashOf(inputJson)) {
      r.fail('preprocessingHash', 'does not match the input object');
    }
    return VisionManifest._(
      modelId: modelId,
      modelVersion: modelVersion,
      files: files,
      input: input,
      output: output,
      labels: labels,
      labelToVisualLabel: mapping,
      preprocessingHash: hash,
      calibrated: calibrated,
    );
  }

  /// Identifies the model.
  final String modelId;

  /// Version of the model.
  final String modelVersion;

  /// The converted model files.
  final List<ModelFile> files;

  /// Preprocessing of the input.
  final InputSpec input;

  /// Meaning of the output.
  final OutputSpec output;

  /// Model labels in output index order.
  final List<String> labels;

  /// Model label to ontology visual label; other labels are never scored.
  final Map<String, String> labelToVisualLabel;

  /// Identifies the preprocessing, for logs.
  final String preprocessingHash;

  /// Whether the scores have been calibrated.
  final bool calibrated;

  /// The file the runtime loads: the one matching [input]'s type.
  ModelFile get modelFile =>
      files.firstWhere((file) => file.variant == input.dtype.name);

  static const int _maxLabel = 200;
  static const int _maxLabels = 1000;
  static const int _maxSide = 4096;
  static final RegExp _labelPattern = RegExp(r'^.{1,200}$');
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  static ModelFile _file(Object? json, String path) {
    final r = JsonReader(json, path);
    final value = ModelFile._(
      variant: r.requireString('variant'),
      file: r.requireString('file'),
      bytes: r.requireInt('bytes', min: 1),
      sha256Hex: r.requireString('sha256', pattern: _sha256Pattern),
    );
    r.done();
    return value;
  }

  static InputSpec _input(Object json, String path) {
    final r = JsonReader(json, path);
    final width = r.requireInt('width', min: 1, max: _maxSide);
    final height = r.requireInt('height', min: 1, max: _maxSide);
    r.requireInt('channels', min: 3, max: 3);
    _requireOnly(r, 'colourOrder', 'rgb');
    _requireOnly(r, 'resize', 'bilinear');
    _requireOnly(r, 'crop', 'none');
    if (!r.requireBool('antialias')) r.fail('antialias', 'only true');
    final dtype = _dtype(r);
    final scale = _scale(r);
    final zeroPoint = r.requireInt('zeroPoint', min: -128, max: 127);
    final mean = _triple(r, 'mean');
    final std = _triple(r, 'std');
    if (std.contains(0)) r.fail('std', 'must not hold zero');
    r.done();
    return InputSpec._(
      width: width,
      height: height,
      dtype: dtype,
      scale: scale,
      zeroPoint: zeroPoint,
      mean: mean,
      std: std,
    );
  }

  static OutputSpec _output(JsonReader r) {
    final dtype = _dtype(r);
    final scale = _scale(r);
    final zeroPoint = r.requireInt('zeroPoint', min: -128, max: 127);
    final name = r.requireString('activation');
    final activation = OutputActivation.values.asNameMap()[name];
    if (activation == null) r.fail('activation', 'unknown activation');
    return OutputSpec._(
      dtype: dtype,
      scale: scale,
      zeroPoint: zeroPoint,
      activation: activation,
    );
  }

  static void _requireOnly(JsonReader r, String key, String supported) {
    if (r.requireString(key) != supported) r.fail(key, 'only $supported');
  }

  static TensorDtype _dtype(JsonReader r) {
    final dtype = TensorDtype.values.asNameMap()[r.requireString('dtype')];
    if (dtype == null) r.fail('dtype', 'unknown type');
    return dtype;
  }

  static double _scale(JsonReader r) {
    final scale = r.requireDouble('scale', min: 0);
    if (scale == 0) r.fail('scale', 'must be positive');
    return scale;
  }

  static List<double> _triple(JsonReader r, String key) => r.requireList(
    key,
    (item, at) {
      if (item is! num || !item.isFinite) {
        throw DecodeException(at, 'expected a finite number');
      }
      return item.toDouble();
    },
    minItems: 3,
    maxItems: 3,
  );

  /// SHA-256 of the object as JSON with sorted keys and no whitespace, as the
  /// conversion computes it.
  static String _hashOf(Object? json) =>
      sha256.convert(utf8.encode(jsonEncode(_sorted(json)))).toString();

  static Object? _sorted(Object? value) => switch (value) {
    final Map<Object?, Object?> map => {
      for (final key in map.keys.cast<String>().toList()..sort())
        key: _sorted(map[key]),
    },
    final List<Object?> list => [for (final item in list) _sorted(item)],
    _ => value,
  };
}
