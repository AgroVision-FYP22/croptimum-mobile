import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'mode_samples.dart' as mode;
import 'placement_samples.dart';

const String sampleRunId = '5b1f6c64-0d3a-4e0f-9a56-3a8c5f2a7c10';
final DateTime sampleAt = DateTime.utc(2026, 12, 15, 9, 30, 15, 250);

/// A mode decision for the golden fixture.
ModeDecisionRecord sampleModeRecord() => ModeDecisionRecord(
  at: sampleAt,
  runId: sampleRunId,
  turnId: 'turn-1',
  preference: ModePreference.mobile,
  decision: ModeDecision(
    mode: ExecutionMode.mobile,
    needsConsent: false,
    reasonCodes: const ['pref_feasible'],
    capabilityWarnings: const ['cached_data.weather.forecast'],
  ),
  snapshot: mode.snap(),
  requestProfile: mode.profile(
    hasImage: true,
    likelyOps: {'disease.identify'},
    localCoverage: 1,
  ),
  configVersion: 1,
);

/// A task outcome for the golden fixture.
TaskOutcomeRecord sampleOutcomeRecord() => TaskOutcomeRecord(
  at: sampleAt,
  runId: sampleRunId,
  correlation: Correlation(
    turnId: 'turn-1',
    revision: 1,
    taskId: 't1',
    attempt: 1,
    requestId: 'req-1',
    op: 'disease.identify',
    site: ExecutionSite.local,
    implId: 'disease.identify-local',
  ),
  status: TaskStatus.ok,
  queueMs: 5,
  latencyMs: 420,
  energyMj: 310,
  gate: 'accepted',
  topScore: 0.91,
);

/// A placement context, plan and policy for the golden fixture: a Hybrid turn
/// with a gateway and a link that just went down, so the vision task goes local.
({PlacementPolicy policy, PlacementContext context, PlacementPlan plan})
samplePlacement() {
  final json = placementConfigJson()..['gatewayConfigured'] = true;
  final config = PlacementConfig.fromJson(json);
  final graph = threeTaskGraph();
  final options = PlacementOptionsBuilder(
    registry: placementRegistry([
      for (final op in [
        'disease.identify',
        'soil.profile',
        'synthesis.compose',
      ]) ...[
        impl(
          op,
          ExecutionSite.local,
          lane: op == 'disease.identify' ? ExecutionLane.vision : null,
        ),
        impl(op, ExecutionSite.cloud),
      ],
    ]),
    config: config,
  ).build(graph: graph, mode: ExecutionMode.hybrid, carriedData: const {});
  final context = contextOf(
    graph: graph,
    options: options,
    snapshot: healthySnapshot(link: LinkState.down),
    budgets: Budgets(
      energyMj: 38000,
      dataBytes: 420000,
      deadlineMs: 22500,
      elapsedMs: 3000,
    ),
    trigger: ReplanTrigger.linkChange,
    epoch: 3,
  );
  final policy = StaticRules(config);
  return (policy: policy, context: context, plan: policy.plan(context));
}

/// The placement record for the golden fixture.
PlacementDecisionRecord samplePlacementRecord() {
  final (:policy, :context, :plan) = samplePlacement();
  return PlacementDecisionRecord(
    at: sampleAt,
    runId: sampleRunId,
    turnId: context.turnId,
    epoch: context.epoch,
    trigger: context.trigger,
    mode: context.mode,
    policy: policy.name,
    configVersion: 1,
    snapshot: context.snapshot,
    budgets: context.budgets,
    searchUs: 1200,
    plan: plan,
  );
}
