import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/recording_log_sink.dart';
import 'log_samples.dart';

/// The keys every `placement_decision` record must have (methodology B7).
const Set<String> placementRecordKeys = {
  'type',
  'v',
  'at',
  'runId',
  'turnId',
  'epoch',
  'trigger',
  'mode',
  'policy',
  'configVersion',
  'snapshot',
  'budgets',
  'plansEvaluated',
  'searchUs',
  'commitNow',
  'tentative',
  'blocked',
  'bindingConstraint',
  'relaxed',
};

/// Routes policies through [RecordingPlacementPolicy] and counts their `plan`
/// calls, so a test can check that each call produced exactly one complete
/// record. Call [verify] from `tearDown`.
final class PlanRig {
  /// Records go to [sink]; the monotonic clock is [clock].
  PlanRig() {
    telemetry = PlacementTelemetry(
      sink: sink,
      clock: clock,
      runId: sampleRunId,
      configVersion: 1,
    );
  }

  /// Where the records land.
  final RecordingLogSink sink = RecordingLogSink();

  /// The clock the telemetry uses.
  final FakeClock clock = FakeClock();

  /// The telemetry under test.
  late final PlacementTelemetry telemetry;

  int _planCalls = 0;

  /// Wraps [policy] so its plans are logged and counted.
  PlacementPolicy wrap(PlacementPolicy policy) =>
      _Counted(RecordingPlacementPolicy(policy, telemetry), () => _planCalls++);

  /// The three baselines for [config], wrapped.
  List<PlacementPolicy> policies(PlacementConfig config) => [
    wrap(AlwaysLocal(config)),
    wrap(AlwaysCloud(config)),
    wrap(StaticRules(config)),
  ];

  /// Fails unless every counted `plan` call wrote exactly one complete record.
  void verify() {
    expect(sink.records, hasLength(_planCalls), reason: 'one record per plan');
    for (final record in sink.records) {
      expect(record.keys.toSet(), placementRecordKeys);
    }
  }
}

final class _Counted implements PlacementPolicy {
  _Counted(this._policy, this._count);

  final PlacementPolicy _policy;
  final void Function() _count;

  @override
  String get name => _policy.name;

  @override
  PlacementPlan plan(PlacementContext context) {
    _count();
    return _policy.plan(context);
  }
}
