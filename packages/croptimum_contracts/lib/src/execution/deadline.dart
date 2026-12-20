import 'clock.dart';

/// A time budget measured on a monotonic clock.
final class Deadline {
  /// Expires [budget] from now.
  Deadline.after(Duration budget, Clock clock)
    : _clock = clock,
      _expiresAt = clock.elapsed + budget;

  final Clock _clock;
  final Duration _expiresAt;

  /// Time left, never negative.
  Duration get remaining {
    final left = _expiresAt - _clock.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  /// Whether no time is left.
  bool get isExpired => remaining == Duration.zero;
}
