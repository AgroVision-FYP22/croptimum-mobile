import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'errors.dart';

/// Values that are plain text, such as dates and crop names.
class TextValueCodec implements ValueCodec {
  const TextValueCodec(this.type);

  @override
  final ValueType type;

  @override
  Object? encode(Object value) {
    if (value is! String) throw ArgumentError('${type.value} must be text.');
    return value;
  }

  @override
  Object decode(Object? json) {
    if (json is! String) throw const FormatException('expected text');
    return json;
  }
}

/// The value types the store can write.
class ValueCodecs {
  ValueCodecs(Iterable<ValueCodec> codecs)
    : _byType = {for (final codec in codecs) codec.type.value: codec} {
    if (_byType.length != codecs.length) {
      throw ArgumentError('Two codecs share a value type.');
    }
  }

  /// The text types known today: dates, crops and advice. Every other type
  /// needs its codec in [extra]. Agents supply theirs, for example
  /// `weatherValueCodecs` in `croptimum_agents`, and the app passes them all.
  factory ValueCodecs.standard({Iterable<ValueCodec> extra = const []}) =>
      ValueCodecs([
        const TextValueCodec(dateValueType),
        const TextValueCodec(ValueType('Crop')),
        const TextValueCodec(ValueType('Advice')),
        ...extra,
      ]);

  final Map<String, ValueCodec> _byType;

  /// Throws [UnregisteredValueTypeException] for an unknown type.
  Map<String, Object?> encode(TypedValue value) {
    final codec = _byType[value.type.value];
    if (codec == null) throw UnregisteredValueTypeException(value.type.value);
    return {'type': value.type.value, 'value': codec.encode(value.value)};
  }

  TypedValue decode(Map<String, Object?> json) {
    final name = json['type'] as String;
    final codec = _byType[name];
    if (codec == null) throw UnregisteredValueTypeException(name);
    return TypedValue(
      type: ValueType(name),
      value: codec.decode(json['value']),
    );
  }
}
