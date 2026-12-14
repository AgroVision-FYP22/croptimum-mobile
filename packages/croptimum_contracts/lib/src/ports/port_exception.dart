import '../json/field_rules.dart';

/// Why a port could not do what was asked.
enum PortErrorCode {
  unavailable('unavailable'),
  corrupt('corrupt'),
  timeout('timeout'),
  invalidArgument('invalid_argument');

  const PortErrorCode(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static PortErrorCode fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// Thrown by ports that other packages implement.
final class PortException implements Exception {
  PortException(this.code, [this.message]);

  final PortErrorCode code;

  /// Diagnostic detail; must not hold user content.
  final String? message;

  @override
  String toString() =>
      'PortException(${code.wireName})${message == null ? '' : ': $message'}';
}
