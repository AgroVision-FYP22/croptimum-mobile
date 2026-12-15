import 'package:croptimum_orchestration/croptimum_orchestration.dart';

/// A sink that keeps the records in memory, as JSON, in the order written.
final class RecordingLogSink implements PlacementLogSink {
  /// Every record written, as the JSON a file would hold.
  final List<Map<String, Object?>> records = [];

  /// How many times [flush] was called.
  int flushes = 0;

  /// Whether [close] was called.
  bool closed = false;

  @override
  Stream<Object> get errors => const Stream.empty();

  @override
  void write(LogRecord record) => records.add(record.toJson());

  @override
  Future<void> flush() async => flushes++;

  @override
  Future<void> close() async => closed = true;
}
