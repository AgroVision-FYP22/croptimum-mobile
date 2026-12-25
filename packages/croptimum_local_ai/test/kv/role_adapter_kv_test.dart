import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fakes.dart';

final plannerAdapter = RoleAdapter(sha256: 'a' * 64);
final retrained = RoleAdapter(sha256: 'c' * 64);
final judgeAdapter = RoleAdapter(sha256: 'b' * 64);

typedef Rig = ({
  LocalSlmHost host,
  RoleKvController controller,
  FakeMonitor monitor,
  MemoryKvEventSink sink,
});

Rig rigFor(FakeBackend backend, KvPolicyMode mode) {
  final monitor = FakeMonitor(memory: mem(3000));
  final sink = MemoryKvEventSink();
  final controller = RoleKvController(
    mode: mode,
    backend: backend,
    monitor: monitor,
    sink: sink,
  );
  final host = LocalSlmHost(
    backend,
    kv: controller,
    residency: const ChatSlmResidency(gracePeriod: Duration(days: 1)),
  )..updateActivity((chatOpen: true, turnActive: true));
  addTearDown(host.close);
  return (host: host, controller: controller, monitor: monitor, sink: sink);
}

RoleResidencyCapabilities withAdapterBytes(int bytes) =>
    RoleResidencyCapabilities(
      sequenceCapacity: 4,
      supportsSequenceCopy: true,
      supportsDiskRestore: true,
      contextTokens: 2048,
      stateVerified: true,
      adapterBytes: bytes,
    );

void main() {
  test('the roles kept ready are named to the caller', () async {
    final rig = rigFor(FakeBackend(), KvPolicyMode.fixedOnDemand);
    expect(rig.host.loadedRoles, isEmpty);

    await rig.host.infer(request(SlmRole.planner));

    expect(rig.host.loadedRoles, rig.controller.residentRoles);
  });

  test(
    'a checkpoint is restored only under the adapter that made it',
    () async {
      final backend = FakeBackend(adapters: {SlmRole.planner: plannerAdapter})
        ..persist(SlmRole.planner);
      final rig = rigFor(backend, KvPolicyMode.fixedOnDemand);
      await rig.host.infer(request(SlmRole.planner));
      expect(backend.calls, contains('generate:planner:restore'));

      for (final other in <Map<SlmRole, RoleAdapter>>[
        {},
        {SlmRole.planner: retrained},
        {SlmRole.planner: RoleAdapter(sha256: 'a' * 64, scale: 0.5)},
      ]) {
        backend
          ..calls.clear()
          ..adapters = other;
        final result = await rig.host.infer(request(SlmRole.planner));
        expect(backend.calls, contains('generate:planner:prefill'));
        expect(result.metrics.reusedPromptTokens, 0);
      }
    },
  );

  test('a checkpoint from before adapters does not match one', () async {
    final backend = FakeBackend()..persist(SlmRole.planner);
    backend.adapters = {SlmRole.planner: plannerAdapter};
    final rig = rigFor(backend, KvPolicyMode.fixedOnDemand);
    await rig.host.infer(request(SlmRole.planner));
    expect(backend.calls, contains('generate:planner:prefill'));
  });

  test('a resident state is not reused under another adapter', () async {
    final backend = FakeBackend(
      capabilities: const RoleResidencyCapabilities(
        sequenceCapacity: 4,
        supportsSequenceCopy: true,
        supportsDiskRestore: false,
        contextTokens: 2048,
        stateVerified: true,
      ),
      adapters: {SlmRole.planner: plannerAdapter, SlmRole.judge: judgeAdapter},
    );
    final rig = rigFor(backend, KvPolicyMode.allResident);
    for (final role in [SlmRole.planner, SlmRole.judge]) {
      await rig.host.infer(request(role));
    }
    backend
      ..calls.clear()
      ..adapters = {SlmRole.planner: retrained, SlmRole.judge: judgeAdapter};
    await rig.host.infer(request(SlmRole.planner));
    await rig.host.infer(request(SlmRole.judge));
    expect(backend.calls.where((call) => call.startsWith('generate')), [
      'generate:planner:prefill',
      'generate:judge:resident',
    ]);
    // The rebuilt state carries the new identity and is reusable again.
    await rig.host.infer(request(SlmRole.planner));
    expect(backend.calls, contains('generate:planner:resident'));
  });

  test('charges adapter memory only while the reading predates it', () async {
    const adapterBytes = 40 << 20;
    int freeBytes(KvEvent event) => event.fields['estimatedFreeBytes']! as int;
    final backend = FakeBackend(capabilities: withAdapterBytes(adapterBytes));
    final rig = rigFor(backend, KvPolicyMode.adaptive);
    await rig.host.infer(request(SlmRole.planner));
    rig.monitor
      ..clock = const Duration(seconds: 1)
      ..set(mem(3000));
    await rig.host.infer(request(SlmRole.planner));
    final dispatches = [
      for (final event in rig.sink.events)
        if (event.kind == 'dispatch') event,
    ];
    expect(freeBytes(dispatches[1]) - freeBytes(dispatches[0]), adapterBytes);
    expect(dispatches[0].fields['adapterBytes'], adapterBytes);
  });

  test('without adapters the memory events are unchanged', () async {
    final rig = rigFor(FakeBackend(), KvPolicyMode.adaptive);
    await rig.host.infer(request(SlmRole.planner));
    final dispatch = rig.sink.events.firstWhere((e) => e.kind == 'dispatch');
    expect(dispatch.fields.containsKey('adapterBytes'), isFalse);
  });
}
