import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_contracts/testing.dart';
import 'package:test/test.dart';

void main() {
  test('FakeClock moves only on request', () {
    final start = Instant.parse('2026-12-16T08:30:00.000Z');
    final clock = FakeClock(start);

    expect(clock.now(), start);
    clock.advance(const Duration(seconds: 90));
    expect(clock.now().toString(), '2026-12-16T08:31:30.000Z');
    clock.set(start);
    expect(clock.now(), start);
  });

  test('FakeIdSource repeats its sequence and yields valid IDs', () {
    final first = FakeIdSource();
    final second = FakeIdSource();
    final ids = [for (var i = 0; i < 20; i++) first.uuid()];

    expect(ids, [for (var i = 0; i < 20; i++) second.uuid()]);
    expect(ids.toSet(), hasLength(20));
    for (final id in ids) {
      expect(TurnId.parse(id).value, id);
    }
  });
}
