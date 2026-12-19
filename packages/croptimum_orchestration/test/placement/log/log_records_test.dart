import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../../support/log_samples.dart';
import '../../support/mode_samples.dart' as mode;
import '../../support/placement_samples.dart';

Object? _fixture(String name) =>
    jsonDecode(File('test/fixtures/placement/$name.json').readAsStringSync());

/// The record as a file would hold it, so numbers compare as they decode.
Object? _asWritten(LogRecord record) => jsonDecode(jsonEncode(record.toJson()));

void main() {
  group('golden fixtures', () {
    test('mode_decision', () {
      expect(_asWritten(sampleModeRecord()), _fixture('mode_decision'));
    });

    test('placement_decision', () {
      expect(
        _asWritten(samplePlacementRecord()),
        _fixture('placement_decision'),
      );
    });

    test('task_outcome', () {
      expect(_asWritten(sampleOutcomeRecord()), _fixture('task_outcome'));
    });
  });

  group('every record', () {
    final records = <LogRecord>[
      sampleModeRecord(),
      samplePlacementRecord(),
      sampleOutcomeRecord(),
    ];

    test('starts with type, version, time and run', () {
      for (final record in records) {
        final json = record.toJson();
        expect(json.keys.take(4), [
          'type',
          'v',
          'at',
          'runId',
        ], reason: record.type);
        expect(json['v'], 1);
        expect(json['at'], '2026-12-15T09:30:15.250Z');
        expect(json['runId'], sampleRunId);
      }
      expect(
        [for (final r in records) r.type],
        ['mode_decision', 'placement_decision', 'task_outcome'],
      );
    });

    test('is a single JSON line when encoded', () {
      for (final record in records) {
        expect(jsonEncode(record.toJson()), isNot(contains('\n')));
      }
    });

    test('rejects a time that is not UTC and an empty run', () {
      expect(
        () => TaskOutcomeRecord(
          at: DateTime(2026, 12, 15),
          runId: sampleRunId,
          correlation: sampleOutcomeRecord().correlation,
          status: TaskStatus.ok,
          latencyMs: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => TaskOutcomeRecord(
          at: sampleAt,
          runId: '',
          correlation: sampleOutcomeRecord().correlation,
          status: TaskStatus.ok,
          latencyMs: 1,
        ),
        throwsArgumentError,
      );
    });
  });

  group('the logged snapshot', () {
    final full = PlacementSnapshot(
      takenAt: DateTime.utc(2026, 12, 15, 9),
      batteryLevel: 0.42,
      charging: false,
      batterySaver: true,
      thermal: ThermalLevel.moderate,
      thermalHeadroom: 0.7,
      availableMemoryBytes: 1500000000,
      lowMemory: false,
      link: LinkState.degraded,
      metered: true,
      rttMsEwma: 123.6,
      failureRateEwma: 0.25,
      upKbpsEstimate: 800,
      downKbpsEstimate: 4000.4,
    );

    test('has whole-number units, with ratios kept as 0 to 1 decimals', () {
      final json = LogSnapshot.toJson(full);
      expect(json.keys.toSet(), {
        'takenAt',
        'batteryLevel',
        'charging',
        'batterySaver',
        'thermal',
        'thermalHeadroom',
        'availableMemoryBytes',
        'lowMemory',
        'link',
        'metered',
        'rttMs',
        'failureRate',
        'upBps',
        'downBps',
      });
      expect(json['rttMs'], 124);
      expect(json['upBps'], 100000);
      expect(json['downBps'], 500050);
      expect(json['availableMemoryBytes'], 1500000000);
      for (final key in ['rttMs', 'upBps', 'downBps', 'availableMemoryBytes']) {
        expect(json[key], isA<int>(), reason: key);
      }
      expect(json['batteryLevel'], 0.42);
      expect(json['failureRate'], 0.25);
      expect(json['thermalHeadroom'], 0.7);
      expect(json['takenAt'], '2026-12-15T09:00:00.000Z');
    });

    test('does not use the contract field names for rates', () {
      final json = LogSnapshot.toJson(full);
      for (final key in [
        'rttMsEwma',
        'failureRateEwma',
        'upKbpsEstimate',
        'downKbpsEstimate',
      ]) {
        expect(json.containsKey(key), isFalse, reason: key);
      }
    });

    test(
      'omits unknown readings and writes only takenAt when nothing is known',
      () {
        expect(
          LogSnapshot.toJson(
            PlacementSnapshot(takenAt: DateTime.utc(2026, 12, 15)),
          ).keys,
          ['takenAt'],
        );
      },
    );

    test('both records that carry a snapshot use it', () {
      final json = _blockedRecord().toJson()['snapshot']! as Map;
      expect(json.containsKey('rttMs'), isTrue);
      expect(json.containsKey('rttMsEwma'), isFalse);
      expect((sampleModeRecord().toJson()['snapshot']! as Map)['rttMs'], 100);
    });
  });

  group('mode_decision', () {
    test('omits the mode when none is feasible, and keeps the reasons', () {
      final record = ModeDecisionRecord(
        at: sampleAt,
        runId: sampleRunId,
        turnId: 'turn-1',
        preference: ModePreference.auto,
        decision: ModeDecision(
          needsConsent: false,
          reasonCodes: const ['link_down', 'no_mode'],
        ),
        snapshot: mode.snap(battery: null),
        requestProfile: mode.profile(),
        configVersion: 1,
      );
      final json = record.toJson();
      expect(json.containsKey('mode'), isFalse);
      expect(json['reasonCodes'], ['link_down', 'no_mode']);
      expect(json['warnings'], isEmpty);
      expect((json['snapshot']! as Map).containsKey('batteryLevel'), isFalse);
    });

    test(
      'the request profile holds flags, counts and operation names only',
      () {
        final json = sampleModeRecord().toJson()['requestProfile']! as Map;
        expect(json.keys.toSet(), {
          'hasImage',
          'imageBytes',
          'likelyOps',
          'liveDataNeeds',
          'cachedDataOps',
          'contextComplete',
          'localCoverage',
          'fastPathEligible',
          'historyRequested',
          'hasPoint',
        });
      },
    );
  });

  group('placement_decision', () {
    test(
      'uses whole-number units and omits what the baselines do not know',
      () {
        final json = samplePlacementRecord().toJson();
        expect(json['searchUs'], isA<int>());
        expect(json['plansEvaluated'], 1);
        expect(json.containsKey('estimate'), isFalse);
        expect(json.containsKey('runnerUp'), isFalse);
        expect(json['budgets'], {
          'energyMj': 38000,
          'dataBytes': 420000,
          'deadlineMs': 22500,
          'elapsedMs': 3000,
        });
      },
    );

    test('lists blocked tasks with their rejections', () {
      final json = _blockedRecord().toJson();
      expect(json['blocked'], [
        {
          'taskId': 't1',
          'rejections': [
            {
              'implId': 'disease.identify-local',
              'gate': 'battery_critical',
              'detail': 'at_or_below_critical',
            },
          ],
        },
      ]);
      expect(json['bindingConstraint'], 'gate:battery_critical');
    });

    test('writes the estimate and the runner-up when the plan has them', () {
      final plan = PlacementPlan(
        planId: 'turn-1#0',
        commitNow: const [],
        tentative: const {},
        bindingConstraint: 'policy_rule',
        blockedTaskIds: const [],
        rejections: const {},
        estimate: PlanEstimate(
          makespanMs: 9800,
          energyMj: 21400,
          bytes: 30000,
          objective: 0.91,
        ),
        runnerUp: RunnerUp(delta: 0.12, differsOn: const ['t1']),
        relaxedConstraints: const ['data_budget'],
      );
      final base = samplePlacementRecord();
      final json = PlacementDecisionRecord(
        at: sampleAt,
        runId: sampleRunId,
        turnId: base.turnId,
        epoch: 0,
        trigger: ReplanTrigger.tasksReady,
        mode: ExecutionMode.hybrid,
        policy: 'lookahead',
        configVersion: 1,
        snapshot: base.snapshot,
        budgets: Budgets(),
        searchUs: 10,
        plan: plan,
      ).toJson();
      expect(json['estimate'], {
        'makespanMs': 9800,
        'energyMj': 21400,
        'bytes': 30000,
        'objective': 0.91,
      });
      expect(json['runnerUp'], {
        'delta': 0.12,
        'differsOn': ['t1'],
      });
      expect(json['relaxed'], ['data_budget']);
    });

    test('rejects a negative search time', () {
      final base = samplePlacementRecord();
      expect(
        () => PlacementDecisionRecord(
          at: sampleAt,
          runId: sampleRunId,
          turnId: base.turnId,
          epoch: 0,
          trigger: base.trigger,
          mode: base.mode,
          policy: base.policy,
          configVersion: 1,
          snapshot: base.snapshot,
          budgets: base.budgets,
          searchUs: -1,
          plan: base.plan,
        ),
        throwsArgumentError,
      );
    });
  });

  group('task_outcome', () {
    TaskOutcomeRecord build({
      TaskStatus status = TaskStatus.ok,
      TaskErrorCode? errorCode,
      int? queueMs,
      int latencyMs = 10,
      int? energyMj,
      int? bytesUp,
      int? bytesDown,
      String? gate,
      double? topScore,
    }) => TaskOutcomeRecord(
      at: sampleAt,
      runId: sampleRunId,
      correlation: sampleOutcomeRecord().correlation,
      status: status,
      errorCode: errorCode,
      queueMs: queueMs,
      latencyMs: latencyMs,
      energyMj: energyMj,
      bytesUp: bytesUp,
      bytesDown: bytesDown,
      gate: gate,
      topScore: topScore,
    );

    test('omits unknown values rather than writing zero', () {
      expect(build().toJson().keys, [
        'type',
        'v',
        'at',
        'runId',
        'turnId',
        'taskId',
        'attempt',
        'op',
        'implId',
        'site',
        'status',
        'latencyMs',
      ]);
    });

    test('keeps a genuine zero', () {
      final json = build(latencyMs: 0, energyMj: 0, bytesUp: 0).toJson();
      expect(json['latencyMs'], 0);
      expect(json['energyMj'], 0);
      expect(json['bytesUp'], 0);
    });

    test('a failure carries its error code on the wire', () {
      final json = build(
        status: TaskStatus.failed,
        errorCode: TaskErrorCode.timeout,
      ).toJson();
      expect(json['status'], 'failed');
      expect(json['errorCode'], 'timeout');
    });

    test(
      'rejects negative values, a non-finite score and an error on success',
      () {
        expect(() => build(latencyMs: -1), throwsArgumentError);
        expect(() => build(queueMs: -1), throwsArgumentError);
        expect(() => build(energyMj: -1), throwsArgumentError);
        expect(() => build(bytesUp: -1), throwsArgumentError);
        expect(() => build(bytesDown: -1), throwsArgumentError);
        expect(() => build(topScore: double.nan), throwsArgumentError);
        expect(() => build(gate: ''), throwsArgumentError);
        expect(
          () => build(errorCode: TaskErrorCode.timeout),
          throwsArgumentError,
        );
      },
    );
  });
}

/// A plan in which the only local option is gated out by a critical battery.
PlacementDecisionRecord _blockedRecord() {
  final config = loadPlacementConfig();
  final graph = graphOf({'t1': 'disease.identify'});
  final options = PlacementOptionsBuilder(
    registry: placementRegistry([
      impl('disease.identify', ExecutionSite.local),
    ]),
    config: config,
  ).build(graph: graph, mode: ExecutionMode.mobile, carriedData: const {});
  final context = contextOf(
    graph: graph,
    options: options,
    mode: ExecutionMode.mobile,
    snapshot: healthySnapshot(battery: 0.05),
  );
  final policy = AlwaysLocal(config);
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
    searchUs: 5,
    plan: policy.plan(context),
  );
}
