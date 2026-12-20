import '../json/field_rules.dart';

/// Why a port could not do what was asked.
enum PortErrorCode {
  /// A model, pack or service is missing.
  unavailable('unavailable'),

  /// Stored data cannot be read.
  corrupt('corrupt'),

  /// The time limit passed.
  timeout('timeout'),

  /// The caller passed a bad value.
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
  /// Reports a failure by [code].
  PortException(this.code, [this.message]);

  /// Kind of failure, for mapping to a task error.
  final PortErrorCode code;

  /// Diagnostic detail; must not hold user content.
  final String? message;

  @override
  String toString() =>
      'PortException(${code.wireName})${message == null ? '' : ': $message'}';
}
