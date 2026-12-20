/// Flutter and LiteRT implementations of the local vision runtime.
///
/// Kept apart from `croptimum_local_ai.dart` so plain Dart packages and
/// scripts can import the main library without loading `dart:ui`.
library;

export 'src/vision/flutter_image_decoder.dart';
export 'src/vision/litert_inference_engine.dart';
