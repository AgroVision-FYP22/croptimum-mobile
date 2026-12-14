import '../json/field_rules.dart';

/// Where an implementation runs.
enum ExecutionSite {
  /// On the phone.
  local('local'),

  /// On the backend.
  cloud('cloud');

  const ExecutionSite(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ExecutionSite fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
