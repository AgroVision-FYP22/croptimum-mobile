import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

/// A clock that moves, and fires its timers, only when a test says so.
final class FakeClock implements Clock {
  Duration _elapsed = Duration.zero;
  final List<_FakeTimer> _timers = [];

  @override
  Duration get elapsed => _elapsed;

  @override
  DateTime nowUtc() => DateTime.utc(2026, 12, 14, 10).add(_elapsed);

  int get pendingTimers => _timers.where((timer) => timer.isActive).length;

  Timer startTimer(Duration delay, void Function() onExpiry) {
    final timer = _FakeTimer(_elapsed + delay, onExpiry);
    _timers.add(timer);
    return timer;
  }

  void advance(Duration by) {
    _elapsed += by;
    for (final timer in [..._timers]) {
      if (timer.isActive && timer.due <= _elapsed) timer.fire();
    }
  }
}

final class _FakeTimer implements Timer {
  _FakeTimer(this.due, this._onExpiry);

  final Duration due;
  final void Function() _onExpiry;

  @override
  bool isActive = true;

  @override
  int tick = 0;

  void fire() {
    isActive = false;
    tick = 1;
    _onExpiry();
  }

  @override
  void cancel() => isActive = false;
}
