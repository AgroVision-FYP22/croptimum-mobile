import 'package:croptimum_contracts/croptimum_contracts.dart';

/// What the app knows about a request before planning starts.
final class RequestFacts {
  /// Creates validated facts. [imageBytes] is zero without an image and
  /// positive with one.
  RequestFacts({
    required this.hasImage,
    this.imageBytes = 0,
    this.text,
    this.structuredOp,
    this.crop,
    this.hasPoint = false,
    this.historyRequested = false,
  }) {
    if (hasImage && imageBytes <= 0) {
      throw ArgumentError('imageBytes must be positive when there is an image');
    }
    if (!hasImage && imageBytes != 0) {
      throw ArgumentError('imageBytes must be 0 when there is no image');
    }
    if (text case final value? when value.isEmpty) {
      throw ArgumentError('text must not be empty when given');
    }
    if (structuredOp case final value? when !_operation.hasMatch(value)) {
      throw ArgumentError('structuredOp must look like agent.operation');
    }
  }

  static final RegExp _operation = RegExp(r'^[a-z]+\.[a-z_]+$');

  /// Whether a photo is attached.
  final bool hasImage;

  /// Size of the photo after compression, in bytes.
  final int imageBytes;

  /// The user's words, if the request is free text.
  final String? text;

  /// The operation an app action asks for directly, such as a button.
  final String? structuredOp;

  /// The crop already known from the turn context.
  final Crop? crop;

  /// Whether a field location is known.
  final bool hasPoint;

  /// Whether the request refers to earlier analyses.
  final bool historyRequested;
}
