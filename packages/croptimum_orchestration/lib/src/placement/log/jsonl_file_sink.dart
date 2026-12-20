import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'log_records.dart';
import 'placement_log_sink.dart';

/// Appends records to a file as JSON Lines: one object per line, one file per
/// run (decision D4).
///
/// Records are buffered and written with asynchronous I/O, so [write] never
/// waits on the disk. The buffer is written when it holds
/// [defaultBufferSize] records, on [flush] and on [close]. The Executor calls
/// [flush] at the end of every turn, so a crash loses at most the turn in
/// progress.
///
/// A write failure is never swallowed: it is counted in [errorCount] and sent
/// to every listener of [errors]. [errors] is a broadcast stream, so a failure
/// with no listener is dropped, and the count is then the only trace. The
/// failed batch is dropped, and [flush] still completes, so a full disk cannot
/// stop a turn.
final class JsonlFileSink implements PlacementLogSink {
  /// Creates a sink that appends to [file], creating its folder if needed.
  JsonlFileSink(this._file, {this.bufferSize = defaultBufferSize}) {
    if (bufferSize < 1) throw ArgumentError('bufferSize must be at least 1');
  }

  /// Creates a sink for run [runId] in [directory], named `run-<runId>.jsonl`.
  factory JsonlFileSink.forRun(Directory directory, String runId) {
    if (runId.isEmpty) throw ArgumentError('runId must not be empty');
    return JsonlFileSink(
      File('${directory.path}${Platform.pathSeparator}run-$runId.jsonl'),
    );
  }

  /// Records buffered before a write starts on its own.
  static const int defaultBufferSize = 64;

  final File _file;

  /// Records buffered before a write starts on its own.
  final int bufferSize;

  final List<String> _buffer = [];
  final StreamController<Object> _errors = StreamController<Object>.broadcast();
  // Writes are chained so batches reach the file in the order they were made.
  Future<void> _lastWrite = Future<void>.value();
  int _errorCount = 0;
  bool _closed = false;
  Future<void>? _closing;

  @override
  Stream<Object> get errors => _errors.stream;

  /// How many batches failed to write, whether or not anyone was listening.
  int get errorCount => _errorCount;

  @override
  void write(LogRecord record) {
    if (_closed) throw StateError('the log sink is closed');
    _buffer.add(jsonEncode(record.toJson()));
    if (_buffer.length >= bufferSize) {
      // A failed write is reported on [errors], so there is nothing to await.
      unawaited(flush());
    }
  }

  @override
  Future<void> flush() {
    if (_buffer.isNotEmpty) {
      final text = '${_buffer.join('\n')}\n';
      _buffer.clear();
      _lastWrite = _lastWrite.then((_) => _append(text));
    }
    return _lastWrite;
  }

  Future<void> _append(String text) async {
    try {
      await _file.parent.create(recursive: true);
      await _file.writeAsString(text, mode: FileMode.append, flush: true);
    } on Object catch (error) {
      _errorCount++;
      _errors.add(error);
    }
  }

  /// Flushes and closes; calling it again, even at the same time, returns the
  /// same future.
  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    await flush();
    await _errors.close();
  }
}
