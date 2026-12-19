import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';

void main() {
  test('counts down and expires exactly at the budget', () {
    final clock = FakeClock()..advance(const Duration(seconds: 100));
    final deadline = Deadline.after(const Duration(seconds: 5), clock);
    expect(deadline.remaining, const Duration(seconds: 5));
    expect(deadline.isExpired, isFalse);

    clock.advance(const Duration(milliseconds: 4999));
    expect(deadline.remaining, const Duration(milliseconds: 1));
    expect(deadline.isExpired, isFalse);

    clock.advance(const Duration(milliseconds: 1));
    expect(deadline.remaining, Duration.zero);
    expect(deadline.isExpired, isTrue);
  });

  test('never reports negative time left', () {
    final clock = FakeClock();
    final deadline = Deadline.after(const Duration(seconds: 1), clock);
    clock.advance(const Duration(seconds: 9));
    expect(deadline.remaining, Duration.zero);
  });

  test('treats a zero or negative budget as already expired', () {
    final clock = FakeClock();
    for (final budget in [Duration.zero, const Duration(seconds: -1)]) {
      final deadline = Deadline.after(budget, clock);
      expect(deadline.isExpired, isTrue);
      expect(deadline.remaining, Duration.zero);
    }
  });

  test('system clock is monotonic and reports UTC', () {
    final clock = SystemClock();
    final first = clock.elapsed;
    expect(clock.elapsed, greaterThanOrEqualTo(first));
    expect(clock.nowUtc().isUtc, isTrue);
  });
}
