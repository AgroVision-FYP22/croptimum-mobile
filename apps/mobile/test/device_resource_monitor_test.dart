import 'dart:async';

import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

const memory = ResourceSample.memory((
  availableBytes: 512 * 1024 * 1024,
  thresholdBytes: 128 * 1024 * 1024,
  lowMemory: false,
  processRssBytes: null,
));

const pressure = ResourceSample.memory((
  availableBytes: null,
  thresholdBytes: null,
  lowMemory: true,
  processRssBytes: null,
));

ResourceSample network(int? id, {bool metered = false}) =>
    ResourceSample.connectivity((
      connected: id != null,
      networkId: id,
      validated: id == null ? null : true,
      metered: id == null ? null : metered,
    ));

ResourceSample battery(int percent, {bool charging = false}) =>
    ResourceSample.power((
      batteryPercent: percent,
      charging: charging,
      batterySaver: false,
    ));

final class FakeDeviceSource implements DeviceResourceSource {
  final controller = StreamController<ResourceSample>(sync: true);
  final requests = <Set<ResourceSignal>>[];
  late Future<List<ResourceSample>> Function(Set<ResourceSignal>) nextSample;

  @override
  Stream<ResourceSample> get events => controller.stream;

  @override
  Future<List<ResourceSample>> sample(Set<ResourceSignal> signals) {
    requests.add(signals);
    return nextSample(signals);
  }
}

void main() {
  late FakeDeviceSource source;
  late Duration time;
  late DeviceResourceMonitor monitor;
  late List<Object> errors;

  setUp(() {
    source = FakeDeviceSource();
    time = Duration.zero;
    errors = [];
    monitor = DeviceResourceMonitor(
      source,
      monotonicClock: () => time,
      notificationDelay: Duration.zero,
      onSourceError: (error, _) => errors.add(error),
    );
  });

  tearDown(() async {
    await monitor.close();
    await source.controller.close();
  });

  test('reads shared observations and refreshes only stale signals', () async {
    source.nextSample = (_) async => [memory];
    expect(monitor.latest.memory.value, isNull);
    expect(monitor.latest.memory.observedAt, isNull);

    final first = await monitor.refresh({
      ResourceSignal.memory,
      ResourceSignal.thermal,
    });
    expect(first.memory.value?.availableBytes, 512 * 1024 * 1024);
    expect(first.thermal.value, isNull);
    expect(first.thermal.observedAt, Duration.zero);

    time += const Duration(seconds: 10);
    source.controller.add(battery(50));
    await monitor.refresh({ResourceSignal.memory, ResourceSignal.power});
    expect(source.requests, hasLength(1));

    time += const Duration(seconds: 7);
    await monitor.refresh({ResourceSignal.memory, ResourceSignal.power});
    expect(source.requests.last, {ResourceSignal.memory});
    expect(monitor.latest.power.observedAt, const Duration(seconds: 10));
    expect(monitor.latest.memory.observedAt, time);
    expect(first.memory.observedAt, Duration.zero);
  });

  test(
    'batches independent requests and deduplicates concurrent reads',
    () async {
      final response = Completer<List<ResourceSample>>();
      source.nextSample = (_) => response.future;
      final first = monitor.refresh({ResourceSignal.memory});
      final second = monitor.refresh({
        ResourceSignal.memory,
        ResourceSignal.storage,
      });
      await Future<void>.delayed(Duration.zero);
      expect(source.requests, [
        {ResourceSignal.memory, ResourceSignal.storage},
      ]);
      response.complete([memory, const ResourceSample.storage(4096)]);
      expect((await first).freeStorageBytes.value, 4096);
      expect((await second).memory.value?.lowMemory, false);
    },
  );

  test('keeps an urgent memory event that arrived during a refresh', () async {
    final response = Completer<List<ResourceSample>>();
    source.nextSample = (_) => response.future;
    final pending = monitor.refresh({ResourceSignal.memory});
    await Future<void>.delayed(Duration.zero);
    final notification = monitor.changes.first;
    time += const Duration(milliseconds: 10);
    source.controller.add(pressure);
    expect(monitor.latest.memory.value?.lowMemory, true);
    final event = await notification;
    expect(event.urgent, true);
    expect(event.signals, {ResourceSignal.memory});
    expect(event.snapshot.memory.observedAt, time);
    response.complete([memory]);
    expect((await pending).memory.value?.lowMemory, true);

    // The event updates pressure but supplies no current byte counts.
    source.nextSample = (_) async => [memory];
    final refreshed = await monitor.refresh({ResourceSignal.memory});
    expect(source.requests, hasLength(2));
    expect(refreshed.memory.value?.availableBytes, 512 * 1024 * 1024);
    expect(refreshed.memory.value?.lowMemory, false);
  });

  test('coalesces routine changes and publishes the latest snapshot', () async {
    final changes = <ResourceChange>[];
    final subscription = monitor.changes.listen(changes.add);
    source.controller.add(battery(48));
    source.controller.add(battery(47));
    source.controller.add(const ResourceSample.thermal(ThermalStatus.light));
    await Future<void>.delayed(Duration.zero);
    expect(changes, hasLength(1));
    expect(changes.single.signals, {
      ResourceSignal.power,
      ResourceSignal.thermal,
    });
    expect(changes.single.snapshot.power.value?.batteryPercent, 47);

    source.controller.add(battery(46));
    await Future<void>.delayed(Duration.zero);
    expect(changes, hasLength(1));
    expect(monitor.latest.power.value?.batteryPercent, 46);

    source.controller.add(battery(20));
    await Future<void>.delayed(Duration.zero);
    expect(changes, hasLength(2));
    source.controller.add(battery(20, charging: true));
    await Future<void>.delayed(Duration.zero);
    expect(changes, hasLength(3));
    await subscription.cancel();
  });

  test('separates gateway reachability and ignores previous routes', () async {
    source.controller.add(network(7));
    final firstRoute = monitor.latest.networkGeneration;
    expect(monitor.latest.connectivity.value?.validated, true);
    expect(monitor.latest.gateway.value, isNull);
    await monitor.refresh({ResourceSignal.gateway});
    expect(source.requests, isEmpty);

    monitor.recordGatewayRequest(
      networkGeneration: firstRoute,
      reachedGateway: true,
      roundTripTime: const Duration(milliseconds: 100),
      downloadBytesPerSecond: 4000,
    );
    monitor.recordGatewayRequest(
      networkGeneration: firstRoute,
      reachedGateway: true,
      roundTripTime: const Duration(milliseconds: 200),
      downloadBytesPerSecond: 8000,
    );
    expect(
      monitor.latest.gateway.value?.roundTripTime,
      const Duration(milliseconds: 125),
    );
    expect(monitor.latest.gateway.value?.downloadBytesPerSecond, 5000);

    monitor.recordGatewayRequest(
      networkGeneration: firstRoute,
      reachedGateway: false,
    );
    expect(monitor.latest.gateway.value?.reachable, false);
    expect(monitor.latest.gateway.value?.consecutiveFailures, 1);
    expect(monitor.latest.connectivity.value?.connected, true);

    final loss = monitor.changes.first;
    source.controller.add(network(null));
    expect((await loss).urgent, true);
    expect(monitor.latest.gateway.value, isNull);

    source.controller.add(network(7, metered: true));
    monitor.recordGatewayRequest(
      networkGeneration: firstRoute,
      reachedGateway: true,
    );
    expect(monitor.latest.gateway.value, isNull);
    expect(monitor.latest.connectivity.value?.metered, true);
  });

  test('reports platform errors without replacing the last reading', () async {
    source.nextSample = (_) async => [memory];
    final initial = await monitor.refresh({ResourceSignal.memory});
    time += const Duration(seconds: 1);
    source.nextSample = (_) async => throw StateError('platform unavailable');
    final result = await monitor.refresh({
      ResourceSignal.memory,
    }, maxAge: Duration.zero);
    expect(errors.single, isA<StateError>());
    expect(result.memory.value, initial.memory.value);
    expect(result.memory.observedAt, initial.memory.observedAt);

    source.nextSample = (_) async => [pressure];
    final recovered = await monitor.refresh({ResourceSignal.memory});
    expect(source.requests, hasLength(3));
    expect(recovered.memory.value?.lowMemory, true);
    expect(recovered.memory.observedAt, time);
  });

  test('a connectivity timeout preserves the route and gateway', () async {
    source.controller.add(network(7));
    final generation = monitor.latest.networkGeneration;
    monitor.recordGatewayRequest(
      networkGeneration: generation,
      reachedGateway: true,
      roundTripTime: const Duration(milliseconds: 100),
    );
    final initial = monitor.latest;
    final changes = <ResourceChange>[];
    final subscription = monitor.changes.listen(changes.add);
    addTearDown(subscription.cancel);

    time += const Duration(seconds: 1);
    final slow = Completer<List<ResourceSample>>();
    source.nextSample = (_) => slow.future;
    final timedOut = await monitor.refresh({
      ResourceSignal.connectivity,
    }, maxAge: Duration.zero);
    expect(errors.single, isA<TimeoutException>());
    expect(timedOut.connectivity.value, initial.connectivity.value);
    expect(timedOut.connectivity.observedAt, initial.connectivity.observedAt);
    expect(timedOut.networkGeneration, generation);
    expect(timedOut.gateway.value, initial.gateway.value);
    expect(changes, isEmpty);

    source.nextSample = (_) async => [network(7)];
    final recovered = await monitor.refresh({ResourceSignal.connectivity});
    expect(source.requests, hasLength(2));
    expect(recovered.networkGeneration, generation);
    expect(recovered.gateway.value, initial.gateway.value);
    expect(recovered.connectivity.observedAt, time);

    slow.complete([network(null)]);
    await Future<void>.delayed(Duration.zero);
    expect(monitor.latest.networkGeneration, generation);
    expect(changes, isEmpty);
  });

  test('an unknown connectivity sample keeps the last route stale', () async {
    source.controller.add(network(7));
    final initial = monitor.latest;
    time += const Duration(seconds: 1);
    source.nextSample = (_) async => [
      ResourceSample.unknown(ResourceSignal.connectivity),
    ];
    final unavailable = await monitor.refresh({
      ResourceSignal.connectivity,
    }, maxAge: Duration.zero);
    expect(unavailable.connectivity.value, initial.connectivity.value);
    expect(
      unavailable.connectivity.observedAt,
      initial.connectivity.observedAt,
    );
    expect(unavailable.networkGeneration, initial.networkGeneration);

    source.nextSample = (_) async => [network(7)];
    await monitor.refresh({ResourceSignal.connectivity});
    expect(source.requests, hasLength(2));
  });

  test('metering is urgent when capabilities arrive after a handoff', () async {
    source.controller.add(network(7));
    final generation = monitor.latest.networkGeneration;
    monitor.recordGatewayRequest(
      networkGeneration: generation,
      reachedGateway: true,
    );

    final handoff = monitor.changes.first;
    source.controller.add(
      const ResourceSample.connectivity((
        connected: true,
        networkId: 8,
        validated: null,
        metered: null,
      )),
    );
    final pending = await handoff;
    expect(pending.urgent, false);
    expect(pending.snapshot.connectivity.value?.metered, isNull);
    expect(pending.snapshot.networkGeneration, generation + 1);
    expect(pending.snapshot.gateway.value, isNull);

    final capabilities = monitor.changes.first;
    source.controller.add(network(8, metered: true));
    final confirmed = await capabilities;
    expect(confirmed.urgent, true);
    expect(confirmed.signals, {ResourceSignal.connectivity});
    expect(confirmed.snapshot.connectivity.value?.metered, true);
    expect(confirmed.snapshot.networkGeneration, generation + 1);
  });

  test('a confirmed validation loss still publishes urgently', () async {
    source.controller.add(network(7));
    final generation = monitor.latest.networkGeneration;
    final loss = monitor.changes.first;
    source.controller.add(
      const ResourceSample.connectivity((
        connected: true,
        networkId: 7,
        validated: false,
        metered: false,
      )),
    );
    final confirmed = await loss;
    expect(confirmed.urgent, true);
    expect(confirmed.snapshot.connectivity.value?.validated, false);
    expect(confirmed.snapshot.networkGeneration, generation);
  });

  test(
    'closing disposes the event subscription and completes pending reads',
    () async {
      final response = Completer<List<ResourceSample>>();
      source.nextSample = (_) => response.future;
      final pending = monitor.refresh({ResourceSignal.memory});
      await Future<void>.delayed(Duration.zero);
      await monitor.close();
      expect(source.controller.hasListener, false);
      await pending;
      response.complete([memory]);
      await Future<void>.delayed(Duration.zero);
      expect(monitor.latest.memory.value, isNull);
    },
  );
}
