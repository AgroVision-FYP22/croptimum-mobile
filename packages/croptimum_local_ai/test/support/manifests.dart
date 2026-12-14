import 'dart:convert';

import 'package:crypto/crypto.dart';

/// A small manifest: a 2×2 int8 input and five labels.
///
/// [edit] changes the JSON after the preprocessing hash is computed; [input]
/// replaces input fields before it.
Map<String, Object?> manifestJson({
  Map<String, Object?> input = const {},
  Map<String, Object?> output = const {},
  void Function(Map<String, Object?> json)? edit,
  String modelSha =
      '0000000000000000000000000000000000000000000000000000000000000000',
  int modelBytes = 4,
}) {
  final inputJson = <String, Object?>{
    'width': 2,
    'height': 2,
    'channels': 3,
    'colourOrder': 'rgb',
    'resize': 'bilinear',
    'antialias': true,
    'crop': 'none',
    'dtype': 'int8',
    'scale': 1.0,
    'zeroPoint': -128,
    'mean': [0, 0, 0],
    'std': [1, 1, 1],
    ...input,
  };
  final canonical = jsonEncode({
    for (final key in inputJson.keys.toList()..sort()) key: inputJson[key],
  });
  final json = <String, Object?>{
    'modelId': 'test-model',
    'modelVersion': '1',
    'source': <String, Object?>{'url': 'https://example.test'},
    'files': [
      {
        'variant': 'int8',
        'file': 'model.tflite',
        'bytes': modelBytes,
        'sha256': modelSha,
      },
    ],
    'input': inputJson,
    'output': <String, Object?>{
      'dtype': 'int8',
      'scale': 0.5,
      'zeroPoint': 10,
      'activation': 'logits',
      ...output,
    },
    'labels': [
      'Apple___scab',
      'Tomato___Late_blight',
      'Tomato___Healthy',
      'Potato___Late_blight',
      'Pepper___Healthy',
    ],
    'labelToVisualLabel': <String, Object?>{
      'Tomato___Late_blight': 'Tomato___Late_blight',
      'Tomato___Healthy': 'Tomato___healthy',
      'Potato___Late_blight': 'Potato___Late_blight',
      'Pepper___Healthy': 'Pepper___healthy',
    },
    'labelMapSource': <String, Object?>{'path': 'diseases.yaml'},
    'preprocessingHash': sha256.convert(utf8.encode(canonical)).toString(),
    'calibrated': false,
  };
  edit?.call(json);
  return json;
}
