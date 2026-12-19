import '../json/field_rules.dart';

/// How work is coordinated for a turn.
enum ExecutionMode {
  /// The phone coordinates and runs the turn on the device.
  mobile('mobile'),

  /// The backend owns the turn.
  cloud('cloud'),

  /// The phone coordinates and may delegate tasks.
  hybrid('hybrid');

  const ExecutionMode(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ExecutionMode fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
