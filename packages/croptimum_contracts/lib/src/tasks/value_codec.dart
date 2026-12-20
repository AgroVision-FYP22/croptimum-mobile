import '../agents/operation_spec.dart';

/// Stores one kind of task value.
///
/// `TypedValue.value` can be any object, so each value type needs a codec to be
/// written to disk. An agent supplies the codec for its own result type, and
/// the app hands it to the durable store.
abstract interface class ValueCodec {
  ValueType get type;

  /// A JSON-compatible form of [value]. Throws [ArgumentError] for a value of
  /// the wrong class.
  Object? encode(Object value);

  Object decode(Object? json);
}
