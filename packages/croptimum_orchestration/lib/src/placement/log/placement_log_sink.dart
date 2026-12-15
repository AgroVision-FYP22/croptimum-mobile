import 'log_records.dart';

/// Where decision and outcome records go. Components never write files
/// directly; the app supplies the implementation.
abstract interface class PlacementLogSink {
  /// Accepts [record]. It must not block the caller.
  void write(LogRecord record);

  /// Completes when every record accepted so far has been written or has failed.
  /// The Executor calls it at the end of each turn.
  Future<void> flush();

  /// Write failures, in order. A failure is reported only to listeners present
  /// when it happens, so the app listens from the start; implementations also
  /// count failures themselves.
  Stream<Object> get errors;

  /// Flushes and releases the sink. No record is accepted afterwards.
  Future<void> close();
}
