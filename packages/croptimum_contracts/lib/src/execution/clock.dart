/// Time source, injectable so tests never wait.
abstract interface class Clock {
  /// Monotonic time since an arbitrary start, for durations and deadlines.
  Duration get elapsed;

  /// Wall-clock time, for timestamps.
  DateTime nowUtc();
}

/// The real clock.
final class SystemClock implements Clock {
  final Stopwatch _stopwatch = Stopwatch()..start();

  @override
  Duration get elapsed => _stopwatch.elapsed;

  @override
  DateTime nowUtc() => DateTime.now().toUtc();
}
