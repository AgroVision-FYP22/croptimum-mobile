import '../../json/field_rules.dart';

/// How far a disease identification can be relied on.
enum DiseaseGate {
  /// The top candidate is taken as the answer.
  accepted('accepted'),

  /// The candidates are too close or too weak to choose between.
  uncertain('uncertain'),

  /// The photo or crop is outside what can be identified.
  outOfScope('out_of_scope');

  const DiseaseGate(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static DiseaseGate fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
