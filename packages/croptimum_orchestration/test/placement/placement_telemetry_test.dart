import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/recording_log_sink.dart';
import '../support/log_samples.dart';
import '../support/mode_samples.dart' as mode;
import '../support/placement_samples.dart';
import '../support/plan_rig.dart';

void main() {
  late RecordingLogSink sink;
  late FakeClock clock;
  late PlacementTelemetry telemetry;

  setUp(() {
    sink = RecordingLogSink();
    clock = FakeClock();
    telemetry = PlacementTelemetry(
      sink: sink,
      clock: clock,
      runId: sampleRunId,
      configVersion: 1,
    );
  });

  test('rejects an empty run id', () {
    expect(
      () => PlacementTelemetry(
        sink: sink,
        clock: clock,
        runId: '',
        configVersion: 1,
      ),
      throwsArgumentError,
    );
  });

  test(
    'recordMode writes one mode_decision stamped by the clock and the run',
    () {
      clock.advance(const Duration(seconds: 3));
      telemetry.recordMode(
        turnId: 'turn-1',
        preference: ModePreference.hybrid,
        decision: ModeDecision(
          mode: ExecutionMode.mobile,
          needsConsent: true,
          reasonCodes: const ['pref_infeasible', 'fallback_used'],
        ),
        snapshot: mode.snap(),
        profile: mode.profile(),
      );
      expect(sink.records, hasLength(1));
      final record = sink.records.single;
      expect(record['type'], 'mode_decision');
      expect(record['at'], '2026-12-14T10:00:03.000Z');
      expect(record['runId'], sampleRunId);
      expect(record['configVersion'], 1);
      expect(record['preference'], 'hybrid');
      expect(record['needsConsent'], isTrue);
    },
  );

  test('recordOutcome writes one task_outcome with the correlation fields', () {
    telemetry.recordOutcome(
      correlation: sampleOutcomeRecord().correlation,
      status: TaskStatus.failed,
      errorCode: TaskErrorCode.unavailable,
      latencyMs: 12,
    );
    final record = sink.records.single;
    expect(record['type'], 'task_outcome');
    expect(record['turnId'], 'turn-1');
    expect(record['taskId'], 't1');
    expect(record['attempt'], 1);
    expect(record['op'], 'disease.identify');
    expect(record['status'], 'failed');
    expect(record['errorCode'], 'unavailable');
  });

  test('flush reaches the sink', () async {
    await telemetry.flush();
    expect(sink.flushes, 1);
  });

  test(
    'every plan produces exactly one complete placement_decision record',
    () {
      final configs = {
        for (final gateway in [false, true])
          gateway: PlacementConfig.fromJson(
            placementConfigJson()..['gatewayConfigured'] = gateway,
          ),
      };
      final snapshots = [
        healthySnapshot(),
        healthySnapshot(link: LinkState.down),
        healthySnapshot(battery: 0.05),
        healthySnapshot(thermal: ThermalLevel.severe),
        healthySnapshot(battery: null, memory: null, thermal: null, link: null),
      ];
      var plans = 0;
      for (final gateway in [false, true]) {
        final config = configs[gateway]!;
        final policies = [
          AlwaysLocal(config),
          AlwaysCloud(config),
          StaticRules(config),
        ];
        for (final registered in [
          [ExecutionSite.local],
          [ExecutionSite.cloud],
          [ExecutionSite.local, ExecutionSite.cloud],
          <ExecutionSite>[],
        ]) {
          for (final executionMode in [
            ExecutionMode.mobile,
            ExecutionMode.hybrid,
          ]) {
            for (final snapshot in snapshots) {
              final graph = threeTaskGraph(running: {'t2'});
              final options = PlacementOptionsBuilder(
                registry: placementRegistry([
                  for (final op in [
                    'disease.identify',
                    'soil.profile',
                    'synthesis.compose',
                  ])
                    for (final site in registered) impl(op, site),
                ]),
                config: config,
              ).build(graph: graph, mode: executionMode, carriedData: const {});
              final context = contextOf(
                graph: graph,
                options: options,
                snapshot: snapshot,
                mode: executionMode,
                epoch: plans,
              );
              for (final policy in policies) {
                final before = sink.records.length;
                RecordingPlacementPolicy(policy, telemetry).plan(context);
                plans++;
                expect(sink.records.length, before + 1);
                final record = sink.records.last;
                expect(record.keys.toSet(), placementRecordKeys);
                expect(record['policy'], policy.name);
                expect(record['epoch'], context.epoch);
                expect(record['mode'], executionMode.wireName);
                expect(
                  record['searchUs'],
                  0,
                  reason: 'the fake clock never moves',
                );
                // Every remaining task is committed, tentative or blocked.
                final accounted = [
                  for (final d in record['commitNow']! as List)
                    (d as Map)['taskId'],
                  for (final d in record['tentative']! as List)
                    (d as Map)['taskId'],
                  for (final b in record['blocked']! as List)
                    (b as Map)['taskId'],
                ]..sort();
                expect(accounted, ['t1', 't3']);
              }
            }
          }
        }
      }
      expect(plans, 2 * 4 * 2 * 5 * 3);
      expect(sink.records, hasLength(plans));
    },
  );

  test('a placement record carries the context it was made from', () {
    final (:policy, :context, :plan) = samplePlacement();
    telemetry.recordPlacement(
      policy: policy,
      context: context,
      plan: plan,
      searchUs: 250,
    );
    final record = sink.records.single;
    expect(record['turnId'], 'turn-1');
    expect(record['epoch'], 3);
    expect(record['trigger'], 'link_change');
    expect((record['snapshot']! as Map)['link'], 'down');
    expect(record['bindingConstraint'], 'gate:link_down');
  });

  group('planAndRecord', () {
    test('writes one record for the plan it returns, timed by the clock', () {
      final (:policy, :context, :plan) = samplePlacement();
      final slow = _SlowPolicy(
        policy,
        clock,
        const Duration(microseconds: 1500),
      );
      final returned = telemetry.planAndRecord(slow, context);
      expect(returned.planId, 'turn-1#3');
      expect(sink.records, hasLength(1));
      expect(sink.records.single['searchUs'], 1500);
      expect(sink.records.single['policy'], 'static_rules');
    });

    test('writes nothing when the policy throws', () {
      final (:policy, :context, plan: _) = samplePlacement();
      expect(
        () => telemetry.planAndRecord(_ThrowingPolicy(policy.name), context),
        throwsStateError,
      );
      expect(sink.records, isEmpty);
    });

    test('refuses a plan that belongs to another turn or epoch', () {
      final (:policy, :context, :plan) = samplePlacement();
      final other = contextOf(
        graph: context.graph,
        options: context.options,
        epoch: context.epoch + 1,
      );
      expect(
        () => telemetry.recordPlacement(
          policy: policy,
          context: other,
          plan: plan,
          searchUs: 1,
        ),
        throwsStateError,
      );
      expect(
        () => telemetry.planAndRecord(_FixedPlanPolicy(plan), other),
        throwsStateError,
      );
      expect(sink.records, isEmpty);
    });
  });

  test('RecordingPlacementPolicy keeps the name and logs each call once', () {
    final (:policy, :context, plan: _) = samplePlacement();
    final recording = RecordingPlacementPolicy(policy, telemetry);
    expect(recording.name, policy.name);
    recording.plan(context);
    recording.plan(context);
    expect(sink.records, hasLength(2));
  });
}

final class _SlowPolicy implements PlacementPolicy {
  _SlowPolicy(this._inner, this._clock, this._takes);

  final PlacementPolicy _inner;
  final FakeClock _clock;
  final Duration _takes;

  @override
  String get name => _inner.name;

  @override
  PlacementPlan plan(PlacementContext context) {
    _clock.advance(_takes);
    return _inner.plan(context);
  }
}

final class _ThrowingPolicy implements PlacementPolicy {
  _ThrowingPolicy(this.name);

  @override
  final String name;

  @override
  PlacementPlan plan(PlacementContext context) => throw StateError('boom');
}

final class _FixedPlanPolicy implements PlacementPolicy {
  _FixedPlanPolicy(this._plan);

  final PlacementPlan _plan;

  @override
  String get name => 'fixed';

  @override
  PlacementPlan plan(PlacementContext context) => _plan;
}
