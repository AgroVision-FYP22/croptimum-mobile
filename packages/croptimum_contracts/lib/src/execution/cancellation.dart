import 'dart:async';

/// Owned by the caller that may cancel work.
final class CancellationSource {
  final Completer<void> _completer = Completer<void>();

  /// The read-only view handed to the work.
  late final CancellationToken token = CancellationToken._(_completer);

  /// Requests cancellation; later calls do nothing.
  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// Lets work see that it should stop.
final class CancellationToken {
  CancellationToken._(this._completer);

  final Completer<void> _completer;

  /// Whether cancellation was requested.
  bool get isCancelled => _completer.isCompleted;

  /// Completes when cancellation is requested.
  Future<void> get whenCancelled => _completer.future;
}
