import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import '../fakes/fake_clock.dart';
import '../fakes/fake_worker.dart';

const Object _keep = Object();

T? _pick<T>(Object? value, T? fallback) =>
    identical(value, _keep) ? fallback : value as T?;

/// A healthy snapshot; pass `null` to make a reading unknown.
PlacementSnapshot snap({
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

/// A profile for a request that needs no operation, with a local planner.
RequestProfile profile({
  bool hasImage = false,
  Set<String> likelyOps = const {},
  Set<String> liveDataNeeds = const {},
  Set<String> cachedDataOps = const {},
  double localCoverage = 1,
  bool fastPathEligible = false,
  bool hasPoint = false,
  bool historyRequested = false,
}) => RequestProfile(
  hasImage: hasImage,
  imageBytes: hasImage ? 200000 : 0,
  likelyOps: likelyOps,
  liveDataNeeds: liveDataNeeds,
  cachedDataOps: cachedDataOps,
  contextComplete: true,
  localCoverage: localCoverage,
  fastPathEligible: fastPathEligible,
  historyRequested: historyRequested,
  hasPoint: hasPoint,
);

/// An installed planning model whose peak memory is 1000 bytes.
PlanningCapability planning({
  bool fastPathEligible = false,
  bool slmInstalled = true,
  Object? peak = _keep,
  int? energyMj,
}) => PlanningCapability(
  fastPathEligible: fastPathEligible,
  slmInstalled: slmInstalled,
  slmPeakBytes: _pick<int>(peak, 1000),
  planningEnergyMj: energyMj,
);

/// A sharing policy that allows everything.
const SharingPolicy shareAll = SharingPolicy(
  allowPhotoUpload: true,
  allowLocation: true,
  allowHistory: true,
);

/// Capabilities for one implementation of [op] with a text input.
AgentCapabilities capabilities(
  String op, {
  String? implId,
  ExecutionSite site = ExecutionSite.local,
}) {
  final agent = op.split('.').first;
  return AgentCapabilities(
    agent: agent,
    op: op,
    implId: implId ?? '$op-${site.wireName}',
    implementationVersion: '1',
    site: site,
    lane: site == ExecutionSite.cloud
        ? ExecutionLane.cloud
        : ExecutionLane.deterministic,
    contractVersion: 1,
    ports: const {'input': 'text'},
    requiredPorts: const {'input'},
    payloadType: 'Sample',
    supportsCancel: false,
  );
}

/// A registry holding the given implementations; each is `(op, site, ready)`.
AgentRegistry registryWith(
  List<(String op, ExecutionSite site, bool ready)> implementations,
) {
  final registry = AgentRegistry(clock: FakeClock());
  for (final (op, site, ready) in implementations) {
    registry.register(
      FakeWorker(capabilities(op, site: site)),
      initiallyReady: ready,
      reason: ready ? null : 'not_ready',
    );
  }
  return registry;
}
