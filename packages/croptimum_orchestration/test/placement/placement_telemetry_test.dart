import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/recording_log_sink.dart';
import '../support/log_samples.dart';
import '../support/mode_samples.dart' as mode;
import '../support/placement_samples.dart';

const _placementKeys = {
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
                final plan = policy.plan(context);
                telemetry.recordPlacement(
                  policy: policy,
                  context: context,
                  plan: plan,
                  searchUs: 7,
                );
                plans++;
                expect(sink.records.length, before + 1);
                final record = sink.records.last;
                expect(record.keys.toSet(), _placementKeys);
                expect(record['policy'], policy.name);
                expect(record['epoch'], context.epoch);
                expect(record['mode'], executionMode.wireName);
                expect(record['searchUs'], 7);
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
}
