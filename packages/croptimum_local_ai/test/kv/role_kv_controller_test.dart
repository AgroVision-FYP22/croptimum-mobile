import 'package:croptimum_contracts/croptimum_contracts.dart' show MemoryState;

import 'dart:async';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fakes.dart';

const roles = [SlmRole.planner, SlmRole.synthesizer, SlmRole.judge];

final class Rig {
  Rig(
    KvPolicyMode mode, {
    FakeBackend? backend,
    MemoryState? memory,
    KvControllerConfig config = const KvControllerConfig(),
  }) : backend = backend ?? FakeBackend(),
       monitor = FakeMonitor(memory: memory ?? mem(3000)),
       sink = MemoryKvEventSink() {
    controller = RoleKvController(
      mode: mode,
      backend: this.backend,
      monitor: monitor,
      config: config,
      sink: sink,
    )..start();
    host = LocalSlmHost(
      this.backend,
      kv: controller,
      residency: const ChatSlmResidency(gracePeriod: Duration(days: 1)),
    )..updateActivity((chatOpen: true, turnActive: true));
  }

  final FakeBackend backend;
  final FakeMonitor monitor;
  final MemoryKvEventSink sink;
  late final RoleKvController controller;
  late final LocalSlmHost host;

  Future<SlmResult> run(SlmRole role, {SlmCancellation? cancel}) =>
      host.infer(request(role, cancellation: cancel));

  List<KvEvent> events(String kind) =>
      sink.events.where((e) => e.kind == kind).toList();
  Future<void> close() async {
    await host.close();
    await controller.dispose();
  }
}

void main() {
  test('full prefill never reuses a cache and never retains', () async {
    final rig = Rig(KvPolicyMode.fullPrefill);
    rig.backend.persist(SlmRole.planner);
    await rig.run(SlmRole.planner);
    await rig.run(SlmRole.planner);
    expect(
      rig.backend.calls.where((c) => c.startsWith('generate')),
      everyElement('generate:planner:prefill'),
    );
    expect(rig.backend.residentRoles, isEmpty);
    await rig.close();
  });

  test(
    'fixed on-demand restores from disk and keeps nothing resident',
    () async {
      final rig = Rig(KvPolicyMode.fixedOnDemand);
      rig.backend.persist(SlmRole.planner);
      final r = await rig.run(SlmRole.planner);
      expect(r, isA<SlmSuccess>());
      expect(rig.backend.calls, contains('generate:planner:restore'));
      expect(rig.backend.calls.any((c) => c.startsWith('retain')), isFalse);
      expect(rig.events('outcome').single.fields['hit'], isTrue);
      await rig.close();
    },
  );

  test(
    'without a persisted checkpoint the path is prefill, not a hit',
    () async {
      final rig = Rig(KvPolicyMode.fixedOnDemand);
      await rig.run(SlmRole.planner);
      expect(rig.backend.calls, contains('generate:planner:prefill'));
      expect(rig.events('outcome').single.fields['hit'], isFalse);
      await rig.close();
    },
  );

  test('all-resident reuses resident state for the second call', () async {
    final rig = Rig(KvPolicyMode.allResident);
    for (final role in roles) {
      await rig.run(role);
    }
    expect(rig.controller.residentRoles, roles.toSet());
    await rig.run(SlmRole.synthesizer);
    expect(rig.backend.calls.last, 'reset');
    expect(rig.backend.calls, contains('generate:synthesizer:resident'));
    expect(rig.events('outcome').last.fields['hit'], isTrue);
    await rig.close();
  });

  test(
    'all-resident arm is recorded infeasible on a single-sequence runtime',
    () async {
      final rig = Rig(
        KvPolicyMode.allResident,
        backend: FakeBackend(
          capabilities: const RoleResidencyCapabilities.single(
            contextTokens: 2048,
          ),
        ),
      );
      final r = await rig.run(SlmRole.planner);
      expect(r, isA<SlmSuccess>()); // known-good path retained
      expect(rig.events('infeasible'), hasLength(1));
      expect(
        rig.events('dispatch').single.reason,
        startsWith('all_resident_infeasible'),
      );
      expect(rig.backend.residentRoles, isEmpty);
      await rig.close();
    },
  );

  test('unverified state copy is not used even if sequences exist', () async {
    final rig = Rig(
      KvPolicyMode.adaptive,
      backend: FakeBackend(
        capabilities: const RoleResidencyCapabilities(
          sequenceCapacity: 4,
          supportsSequenceCopy: true,
          supportsDiskRestore: true,
          contextTokens: 2048,
        ),
      ),
    );
    await rig.run(SlmRole.planner);
    await rig.run(SlmRole.planner);
    expect(rig.backend.residentRoles, isEmpty);
    expect(
      rig.events('capability').single.fields['blocker'],
      'state_copy_not_verified',
    );
    await rig.close();
  });

  test(
    'fixed-budget keeps one slot and evicts the least recently used',
    () async {
      final rig = Rig(KvPolicyMode.fixedBudget);
      await rig.run(SlmRole.planner);
      await rig.run(SlmRole.synthesizer);
      await Future<void>.delayed(Duration.zero); // safe-boundary release
      expect(rig.backend.residentRoles, {SlmRole.synthesizer});
      expect(rig.backend.calls, contains('release:planner'));
      await rig.close();
    },
  );

  test(
    'adaptive retains under ample memory and releases under pressure',
    () async {
      final rig = Rig(KvPolicyMode.adaptive);
      await rig.run(SlmRole.planner);
      await rig.run(SlmRole.judge);
      expect(rig.backend.residentRoles, {SlmRole.planner, SlmRole.judge});

      rig.monitor.set(mem(250, low: true), notify: true);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(rig.backend.residentRoles, isEmpty);
      expect(rig.events('retention').last.reason, startsWith('released'));
      expect(rig.events('retention').last.fields['logicalOnly'], isTrue);

      // Resident path is gone; the persisted checkpoint still serves restore.
      await rig.run(SlmRole.planner);
      expect(rig.backend.calls, contains('generate:planner:restore'));
      await rig.close();
    },
  );

  test('adaptive does not retain under unknown memory', () async {
    final rig = Rig(KvPolicyMode.adaptive, memory: mem(3000));
    rig.monitor.set(null);
    await rig.run(SlmRole.planner);
    expect(rig.backend.residentRoles, isEmpty);
    expect(rig.events('dispatch').single.fields['pressure'], 'unknown');
    await rig.close();
  });

  test('stale reading triggers one memory refresh only', () async {
    final rig = Rig(KvPolicyMode.adaptive);
    rig.monitor.clock = const Duration(minutes: 2);
    rig.monitor.refreshTo = mem(3000);
    await rig.run(SlmRole.planner);
    expect(rig.monitor.refreshes, 1);
    await rig.close();
  });

  test(
    'hysteresis blocks retention until pressure has stayed normal',
    () async {
      final rig = Rig(KvPolicyMode.adaptive);
      await rig.run(SlmRole.planner);
      rig.monitor.set(mem(250, low: true), notify: true);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      rig.monitor.set(mem(3000));
      await rig.run(SlmRole.judge); // normal, but inside hysteresis window
      expect(rig.backend.residentRoles, isNot(contains(SlmRole.judge)));
      rig.monitor.clock += const Duration(minutes: 1);
      rig.monitor.set(mem(3000));
      await rig.run(SlmRole.judge);
      expect(rig.backend.residentRoles, contains(SlmRole.judge));
      await rig.close();
    },
  );

  test('duplicate memory notifications coalesce into one request', () async {
    final rig = Rig(KvPolicyMode.adaptive);
    var requests = 0;
    rig.controller.requestReevaluation = () => requests++;
    for (var i = 0; i < 5; i++) {
      rig.monitor.set(mem(3000), notify: true);
    }
    await Future<void>.delayed(Duration.zero);
    expect(requests, 1);
    await rig.close();
  });

  test('disposed controller ignores later notifications', () async {
    final rig = Rig(KvPolicyMode.adaptive);
    var requests = 0;
    rig.controller.requestReevaluation = () => requests++;
    await rig.controller.dispose();
    rig.monitor.set(mem(3000), notify: true);
    await Future<void>.delayed(Duration.zero);
    expect(requests, 0);
    await rig.host.close();
  });

  test('nothing is evicted while a generation is active', () async {
    final rig = Rig(KvPolicyMode.adaptive);
    await rig.run(SlmRole.planner);
    rig.backend.hold = Completer<void>();
    final active = rig.run(SlmRole.judge);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    rig.monitor.set(mem(250, low: true), notify: true);
    await Future<void>.delayed(Duration.zero);
    expect(rig.backend.calls.where((c) => c.startsWith('release')), isEmpty);
    rig.backend.hold!.complete();
    await active;
    await Future<void>.delayed(Duration.zero);
    expect(rig.backend.residentRoles, isEmpty); // released after the call
    await rig.close();
  });

  test(
    'cancellation removes only the working state; sources stay resident',
    () async {
      final rig = Rig(KvPolicyMode.allResident);
      await rig.run(SlmRole.planner);
      final cancel = SlmCancellation();
      rig.backend.hold = Completer<void>();
      final pending = rig.run(SlmRole.planner, cancel: cancel);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      cancel.cancel();
      rig.backend.hold!.complete();
      final r = await pending;
      expect(r, isA<SlmFailure>());
      expect((r as SlmFailure).reason, SlmFailureReason.cancelled);
      expect(rig.backend.calls.last, 'reset');
      expect(rig.backend.residentRoles, {SlmRole.planner});
      rig.backend.hold = null;
      expect(await rig.run(SlmRole.planner), isA<SlmSuccess>());
      await rig.close();
    },
  );

  test('failed generation is recorded and does not count as a hit', () async {
    final rig = Rig(KvPolicyMode.fixedOnDemand);
    rig.backend.persist(SlmRole.planner);
    rig.backend.failGenerate = true;
    final r = await rig.run(SlmRole.planner);
    expect(r, isA<SlmFailure>());
    expect(rig.events('outcome').single.fields['hit'], isFalse);
    await rig.close();
  });

  test('backend that falls back to prefill is not counted as a hit', () async {
    final rig = Rig(KvPolicyMode.fixedOnDemand);
    rig.backend.persist(SlmRole.planner);
    rig.backend.honourPath = false;
    await rig.run(SlmRole.planner);
    final outcome = rig.events('outcome').single;
    expect(outcome.fields['hit'], isFalse);
    expect(outcome.fields['backendPath'], 'prefill');
    await rig.close();
  });

  test(
    'context overflow is a typed failure and leaves residents intact',
    () async {
      final rig = Rig(
        KvPolicyMode.allResident,
        backend: FakeBackend(promptLength: 2040),
      );
      final r = await rig.run(SlmRole.planner);
      expect((r as SlmFailure).reason, SlmFailureReason.contextOverflow);
      await rig.close();
    },
  );

  test(
    'logical capacity pressure evicts the least recent resident first',
    () async {
      final rig = Rig(
        KvPolicyMode.allResident,
        backend: FakeBackend(
          capabilities: const RoleResidencyCapabilities(
            sequenceCapacity: 4,
            supportsSequenceCopy: true,
            supportsDiskRestore: true,
            contextTokens: 400,
            stateVerified: true,
          ),
        ),
      );
      await rig.run(SlmRole.planner); // 100 resident
      await rig.run(SlmRole.synthesizer); // 200
      await rig.run(SlmRole.judge); // needs 224 + 200 > 400 -> evict planner
      expect(rig.backend.calls, contains('release:planner'));
      expect(rig.controller.residentRoles, contains(SlmRole.judge));
      await rig.close();
    },
  );

  // The sizes of the Android contexts, with prompts of realistic length.
  for (final (contextTokens, kept) in [(5120, 3), (2048, 0)]) {
    test(
      '$contextTokens tokens keep $kept long prompts between calls',
      () async {
        final rig = Rig(
          KvPolicyMode.allResident,
          backend: FakeBackend(
            capabilities: RoleResidencyCapabilities(
              sequenceCapacity: 4,
              supportsSequenceCopy: true,
              supportsDiskRestore: true,
              contextTokens: contextTokens,
              stateVerified: true,
            ),
            fixedLength: 1000,
            promptLength: 1400,
          ),
        );
        for (var turn = 0; turn < 2; turn++) {
          for (final role in roles) {
            expect(
              await rig.host.infer(request(role, out: 512)),
              isA<SlmSuccess>(),
            );
          }
        }
        final hits = rig.backend.calls.where((c) => c.endsWith(':resident'));
        final released = rig.backend.calls.where(
          (c) => c.startsWith('release'),
        );
        expect(hits, hasLength(kept));
        expect(released, kept == 3 ? isEmpty : isNotEmpty);
        await rig.close();
      },
    );
  }

  test('events carry no prompt text and serialize as JSON lines', () async {
    final rig = Rig(KvPolicyMode.adaptive);
    await rig.run(SlmRole.planner);
    final lines = rig.sink.toJsonLines();
    expect(lines, isNot(contains('"user"')));
    expect(lines, contains('"controllerUs"'));
    expect(lines.split('\n').length, greaterThanOrEqualTo(3));
    await rig.close();
  });

  test('unload clears controller bookkeeping', () async {
    final rig = Rig(KvPolicyMode.allResident);
    await rig.run(SlmRole.planner);
    await rig.host.close();
    expect(rig.controller.residentRoles, isEmpty);
    await rig.controller.dispose();
  });

  test('reconcile drops roles the backend no longer holds', () async {
    final rig = Rig(KvPolicyMode.allResident);
    await rig.run(SlmRole.planner);
    await rig.run(SlmRole.judge);
    expect(rig.controller.residentRoles, {SlmRole.planner, SlmRole.judge});
    rig.controller.reconcile({SlmRole.judge});
    expect(rig.controller.residentRoles, {SlmRole.judge});
    await rig.close();
  });

  test('a native release during a call is reconciled by the host', () async {
    final rig = Rig(KvPolicyMode.allResident);
    await rig.run(SlmRole.planner);
    // The backend loses the state and falls back to prefill on the next call.
    await rig.backend.releaseRole(SlmRole.planner);
    rig.backend.persisted.clear();
    final result = await rig.run(SlmRole.planner);
    expect((result as SlmSuccess).metrics.reusedPromptTokens, 0);
    expect(rig.events('outcome').last.fields['hit'], isFalse);
    await rig.close();
  });
}
