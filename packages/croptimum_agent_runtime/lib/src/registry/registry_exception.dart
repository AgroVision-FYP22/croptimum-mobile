/// Why the registry refused a call.
enum RegistryErrorCode {
  /// The `implId` is already registered.
  duplicateImpl('duplicate_impl'),

  /// The ports or payload type differ from the operation's first registration.
  signatureMismatch('signature_mismatch'),

  /// Registration has closed.
  sealed('sealed'),

  /// No implementation has that `implId`.
  unknownImpl('unknown_impl'),

  /// The capabilities name an unsupported contract version or unknown ports.
  invalidCapabilities('invalid_capabilities');

  const RegistryErrorCode(this.wireName);

  /// Stable code, for logs and messages.
  final String wireName;
}

/// Thrown when a registry call cannot be honoured.
final class RegistryException implements Exception {
  /// Reports a refusal by [code].
  RegistryException(this.code, [this.message]);

  /// Kind of refusal.
  final RegistryErrorCode code;

  /// Diagnostic detail.
  final String? message;

  @override
  String toString() =>
      'RegistryException(${code.wireName})'
      '${message == null ? '' : ': $message'}';
}
