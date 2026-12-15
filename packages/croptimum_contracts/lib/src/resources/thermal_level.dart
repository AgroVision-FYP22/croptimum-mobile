import '../json/field_rules.dart';

/// Device heat, from coolest to hottest, so `index` orders severity.
enum ThermalLevel {
  /// No throttling.
  none('none'),

  /// Slightly warm.
  light('light'),

  /// Noticeably warm.
  moderate('moderate'),

  /// Performance is limited.
  severe('severe'),

  /// Heavy throttling.
  critical('critical'),

  /// The device is about to protect itself.
  emergency('emergency'),

  /// The device is shutting down.
  shutdown('shutdown');

  const ThermalLevel(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Whether this level is at least as hot as [other].
  bool atLeast(ThermalLevel other) => index >= other.index;

  /// Decodes a wire name found at [path].
  static ThermalLevel fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
