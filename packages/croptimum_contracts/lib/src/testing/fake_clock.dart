import '../common/clock.dart';
import '../common/instant.dart';

/// A clock that moves only when a test tells it to.
final class FakeClock implements Clock {
  FakeClock(this._now);

  Instant _now;

  @override
  Instant now() => _now;

  void advance(Duration duration) => _now = _now.add(duration);

  /// Jumps to any time, including an earlier one, to imitate a clock change.
  void set(Instant instant) => _now = instant;
}
