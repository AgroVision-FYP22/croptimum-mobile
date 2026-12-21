import 'package:croptimum_contracts/croptimum_contracts.dart' show MemoryState;
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fakes.dart';

void main() {
  const config = KvBudgetConfig(
    safetyReserveBytes: 100 << 20,
    lowPressureFreeBytes: 300 << 20,
    maxReadingAge: Duration(seconds: 15),
  );
  KvBudget budget(MemoryState? state, {Duration at = Duration.zero,
      Duration now = Duration.zero, KvBudgetConfig cfg = config}) {
    final monitor = FakeMonitor(memory: state, observedAt: at)..clock = now;
    return computeKvBudget(
      reading: monitor.latest.memory, now: now, config: cfg);
  }

  test('fresh ample memory is normal and subtracts threshold and reserve', () {
    final b = budget(mem(2000));
    expect(b.basis, KvMemoryBasis.fresh);
    expect(b.pressure, KvPressure.normal);
    expect(b.freeBytes, (2000 - 200 - 100) << 20);
  });

  test('unknown reading admits nothing by default', () {
    final b = budget(null);
    expect(b.pressure, KvPressure.unknown);
    expect(b.freeBytes, 0);
  });

  test('stale reading is not treated as unlimited', () {
    final b = budget(mem(4000), now: const Duration(minutes: 5));
    expect(b.basis, KvMemoryBasis.stale);
    expect(b.freeBytes, 0);
  });

  test('configurable conservative allowance for unknown readings', () {
    final b = budget(
      null,
      cfg: const KvBudgetConfig(unknownAllowanceBytes: 64 << 20),
    );
    expect(b.freeBytes, 64 << 20);
    expect(b.pressure, KvPressure.unknown);
  });

  test('system low-memory flag is critical regardless of bytes', () {
    final b = budget(mem(4000, low: true));
    expect(b.pressure, KvPressure.critical);
  });

  test('app budget bounds free bytes using process RSS', () {
    final b = budget(
      mem(4000, rssMiB: 900),
      cfg: const KvBudgetConfig(
        appBudgetBytes: 1200 << 20,
        safetyReserveBytes: 100 << 20,
        lowPressureFreeBytes: 50 << 20,
      ),
    );
    expect(b.reason, 'app_budget');
    expect(b.freeBytes, (1200 - 900 - 100) << 20);
  });

  test('app budget without RSS is unknown, not unlimited', () {
    final b = budget(
      (availableBytes: 4000 << 20, thresholdBytes: 0, lowMemory: false, processRssBytes: null),
      cfg: const KvBudgetConfig(appBudgetBytes: 1 << 30),
    );
    expect(b.pressure, KvPressure.unknown);
    expect(b.freeBytes, 0);
  });

  test('low pressure between reserve and low threshold', () {
    expect(budget(mem(500)).pressure, KvPressure.low);
  });
}
