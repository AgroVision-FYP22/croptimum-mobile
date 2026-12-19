import '../../json/field_rules.dart';

/// What a disease lookup is asked about.
enum LookupAspect {
  /// What the damage looks like.
  symptoms('symptoms'),

  /// What causes it.
  cause('cause'),

  /// How to manage it.
  control('control'),

  /// How to avoid it.
  prevention('prevention'),

  /// Everything available.
  all('all');

  const LookupAspect(this.wireName);

  /// Name used in JSON and in the `aspect` input.
  final String wireName;

  /// Decodes a wire name found at [path].
  static LookupAspect fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
