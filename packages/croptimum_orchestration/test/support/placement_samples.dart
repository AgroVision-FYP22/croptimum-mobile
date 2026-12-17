import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import '../fakes/fake_clock.dart';
import '../fakes/fake_worker.dart';

/// The committed config file; tests run with the package as working directory.
PlacementConfig loadPlacementConfig() => PlacementConfig.parse(
  File('config/placement_config.v1.json').readAsStringSync(),
);

/// The committed config file as decoded JSON, for tests that change one value.
Map<String, Object?> placementConfigJson() =>
    jsonDecode(File('config/placement_config.v1.json').readAsStringSync())
        as Map<String, Object?>;

/// An option with sensible defaults: a ready local deterministic one.
ImplementationOption option({
  String taskId = 't1',
  String? implId,
  ExecutionSite site = ExecutionSite.local,
  ExecutionLane? lane,
  bool ready = true,
  String? reason,
  OptionEstimate? estimate,
  Set<SensitiveData> sensitiveData = const {},
}) {
  final id = implId ?? '$taskId-${site.wireName}';
  return ImplementationOption(
    taskId: taskId,
    implId: id,
    site: site,
    lane:
        lane ??
        (site == ExecutionSite.cloud
            ? ExecutionLane.cloud
            : ExecutionLane.deterministic),
    estimate: estimate ?? OptionEstimate.unknown(),
    availability: Availability(
      implId: id,
      generation: 0,
      ready: ready,
      reason: ready ? null : (reason ?? 'not_ready'),
      observedAt: DateTime.utc(2026, 12, 15, 9),
    ),
    sensitiveData: sensitiveData,
  );
}

/// A graph of tasks with the given operations and no dependencies.
InMemoryTaskGraphView graphOf(
  Map<String, String> ops, {
  Map<String, Set<String>> dependencies = const {},
  Set<String> completed = const {},
  Set<String> running = const {},
}) => InMemoryTaskGraphView(
  ops: ops,
  dependencies: dependencies,
  completed: completed,
  running: running,
);

/// t1 and t2 are independent; t3 needs t1.
InMemoryTaskGraphView threeTaskGraph({
  Set<String> completed = const {},
  Set<String> running = const {},
}) => graphOf(
  {'t1': 'disease.identify', 't2': 'soil.profile', 't3': 'synthesis.compose'},
  dependencies: {
    't3': {'t1'},
  },
  completed: completed,
  running: running,
);

/// A context over [graph]; each parameter has a healthy default.
PlacementContext contextOf({
  required TaskGraphView graph,
  Map<String, List<ImplementationOption>> options = const {},
  PlacementSnapshot? snapshot,
  ExecutionMode mode = ExecutionMode.hybrid,
  Budgets? budgets,
  SharingPolicy sharing = const SharingPolicy(
    allowPhotoUpload: true,
    allowLocation: true,
    allowHistory: true,
  ),
  Map<String, Duration> evidenceAge = const {},
  ReplanTrigger trigger = ReplanTrigger.tasksReady,
  int epoch = 0,
  String turnId = 'turn-1',
}) => PlacementContext(
  turnId: turnId,
  epoch: epoch,
  mode: mode,
  graph: graph,
  options: options,
  snapshot: snapshot ?? healthySnapshot(),
  budgets: budgets ?? Budgets(),
  sharing: sharing,
  evidenceAge: evidenceAge,
  trigger: trigger,
);

/// A healthy snapshot; pass `null` to make a reading unknown.
PlacementSnapshot healthySnapshot({
  Object? battery = _keep,
  Object? charging = _keep,
  Object? thermal = _keep,
  Object? memory = _keep,
  Object? link = _keep,
  Object? rtt = _keep,
  Object? failure = _keep,
}) => PlacementSnapshot(
  takenAt: DateTime.utc(2026, 12, 15, 9),
  batteryLevel: _pick<double>(battery, 0.8),
  charging: _pick<bool>(charging, false),
  thermal: _pick<ThermalLevel>(thermal, ThermalLevel.none),
  availableMemoryBytes: _pick<int>(memory, 4000000000),
  link: _pick<LinkState>(link, LinkState.up),
  rttMsEwma: _pick<double>(rtt, 100),
  failureRateEwma: _pick<double>(failure, 0.01),
);

const Object _keep = Object();

T? _pick<T>(Object? value, T? fallback) =>
    identical(value, _keep) ? fallback : value as T?;

/// Declares one implementation for [placementRegistry].
typedef ImplSpec = ({
  String op,
  ExecutionSite site,
  ExecutionLane lane,
  bool ready,
  String? reason,
});

/// Shorthand for an [ImplSpec].
ImplSpec impl(
  String op,
  ExecutionSite site, {
  ExecutionLane? lane,
  bool ready = true,
  String? reason,
}) => (
  op: op,
  site: site,
  lane:
      lane ??
      (site == ExecutionSite.cloud
          ? ExecutionLane.cloud
          : ExecutionLane.deterministic),
  ready: ready,
  reason: reason,
);

/// A registry holding the given implementations.
AgentRegistry placementRegistry(List<ImplSpec> specs) {
  final registry = AgentRegistry(clock: FakeClock());
  for (final spec in specs) {
    registry.register(
      FakeWorker(
        AgentCapabilities(
          agent: spec.op.split('.').first,
          op: spec.op,
          implId: '${spec.op}-${spec.site.wireName}',
          implementationVersion: '1',
          site: spec.site,
          lane: spec.lane,
          contractVersion: 1,
          ports: const {'input': 'text'},
          requiredPorts: const {'input'},
          payloadType: 'Sample',
          supportsCancel: false,
        ),
      ),
      initiallyReady: spec.ready,
      reason: spec.ready ? null : (spec.reason ?? 'not_ready'),
    );
  }
  return registry;
}
