/// One diagnostic event from a worker or the runtime.
///
/// It names the kind of error, never its message, so it cannot carry user text,
/// photos, locations or credentials.
final class DiagnosticEntry {
  /// Creates an entry for [event] raised by [component].
  DiagnosticEntry({
    required this.component,
    required this.event,
    this.requestId,
    required this.errorType,
    this.stackTrace,
  }) {
    if (component.isEmpty) throw ArgumentError('component must not be empty');
    if (event.isEmpty) throw ArgumentError('event must not be empty');
    if (errorType.isEmpty) throw ArgumentError('errorType must not be empty');
  }

  /// Who reported it, such as an implementation ID.
  final String component;

  /// A short stable code for what happened, such as `unexpected_exception`.
  final String event;

  /// The request it happened under, when there was one.
  final String? requestId;

  /// The runtime type name of the error, without its message.
  final String errorType;

  /// Where it was thrown, when known.
  final StackTrace? stackTrace;
}

/// Receives diagnostics from workers. The app supplies the implementation, so
/// components never write files themselves.
abstract interface class DiagnosticSink {
  /// Records [entry]. Must not throw.
  void report(DiagnosticEntry entry);
}
