import '../json/field_rules.dart';

/// A crop the specialist agents cover.
enum Crop {
  /// Tomato.
  tomato('tomato'),

  /// Potato.
  potato('potato'),

  /// Capsicum, also called bell pepper.
  capsicum('capsicum');

  const Crop(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static Crop fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
