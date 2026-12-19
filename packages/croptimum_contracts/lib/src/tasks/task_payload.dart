import '../json/decode_exception.dart';

/// Typed body of a task input or result.
abstract interface class TaskPayload {
  /// Stable tag that selects the decoder, e.g. `Disease`.
  String get payloadType;

  /// JSON form of the body, without the tag.
  Map<String, Object?> toJson();
}

/// Decodes one payload type from the JSON found at [path].
typedef PayloadDecoder = TaskPayload Function(Object? json, String path);

/// The payload types a decoder of requests and results understands.
final class PayloadDecoders {
  /// [decoders] is keyed by `payloadType`.
  PayloadDecoders(Map<String, PayloadDecoder> decoders)
    : _decoders = Map.unmodifiable(decoders);

  final Map<String, PayloadDecoder> _decoders;

  /// Decodes [json] as [payloadType], rejecting unknown types.
  TaskPayload decode(
    String payloadType,
    Object? json, {
    required String typePath,
    required String payloadPath,
  }) {
    final decoder = _decoders[payloadType];
    if (decoder == null) {
      throw DecodeException(typePath, 'unknown payload type');
    }
    return decoder(json, payloadPath);
  }
}
