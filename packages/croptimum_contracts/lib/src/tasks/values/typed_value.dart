/// A value that can be a task input or a result payload.
abstract interface class TypedValue {
  /// A versioned name such as `weather.Forecast/1`, used to decode it.
  String get type;
}

/// A short piece of text, such as a crop or a topic.
final class TextValue implements TypedValue {
  /// Throws [FormatException] if [text] is empty or too long.
  TextValue(this.text) {
    if (text.isEmpty || text.runes.length > maxLength) {
      throw const FormatException('text is empty or too long');
    }
  }

  static const String typeName = 'text/1';
  static const int maxLength = 256;

  final String text;

  @override
  String get type => typeName;

  @override
  bool operator ==(Object other) => other is TextValue && other.text == text;

  @override
  int get hashCode => text.hashCode;
}
