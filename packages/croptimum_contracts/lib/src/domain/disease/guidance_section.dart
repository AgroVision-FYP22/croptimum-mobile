import '../../json/field_rules.dart';

/// A part of the reference guidance about a subject. Chemical control has no
/// value here: products and doses are `Treatment` rows, never guidance text.
enum GuidanceSection {
  /// What the damage looks like.
  symptoms('symptoms'),

  /// What causes it.
  cause('cause'),

  /// When it spreads.
  conditions('conditions'),

  /// How to avoid it.
  prevention('prevention'),

  /// How to manage it through farming practice.
  culturalControl('cultural_control'),

  /// Varieties that resist it.
  resistantVarieties('resistant_varieties');

  const GuidanceSection(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static GuidanceSection fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
