import '../json/field_rules.dart';

/// Whether the phone can reach the cloud gateway.
enum LinkState {
  /// Reachable and healthy.
  up('up'),

  /// Reachable but impaired.
  degraded('degraded'),

  /// Not reachable.
  down('down'),

  /// Coming back after an outage.
  recovering('recovering');

  const LinkState(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static LinkState fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
