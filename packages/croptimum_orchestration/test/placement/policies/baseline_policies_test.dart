import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../../support/placement_samples.dart';
import '../../support/plan_rig.dart';

PlacementConfig _config({required bool gateway}) {
  final json = placementConfigJson();
  json['gatewayConfigured'] = gateway;
  return PlacementConfig.fromJson(json);
}

enum _Sites { localOnly, cloudOnly, both }

const _ops = ['disease.identify', 'soil.profile', 'synthesis.compose'];

/// Registers the three operations of the sample graph on the given sites. The
/// identification runs on the vision lane when it runs locally.
List<ImplSpec> _specs(_Sites sites) => [
  for (final op in _ops) ...[
    if (sites != _Sites.cloudOnly)
      impl(
        op,
        ExecutionSite.local,
        lane: op == 'disease.identify' ? ExecutionLane.vision : null,
      ),
    if (sites != _Sites.localOnly) impl(op, ExecutionSite.cloud),
  ],
];

PlacementContext _context({
  required _Sites sites,
  required PlacementConfig config,
  ExecutionMode mode = ExecutionMode.hybrid,
  ResourceSnapshot? snapshot,
  Set<String> completed = const {},
  Set<String> running = const {},
}) {
  final graph = threeTaskGraph(completed: completed, running: running);
  final options = PlacementOptionsBuilder(
    registry: placementRegistry(_specs(sites)),
    config: config,
  ).build(graph: graph, mode: mode, carriedData: const {});
  return contextOf(
    graph: graph,
    options: options,
    snapshot: snapshot,
    mode: mode,
  );
}

/// A compact view of a plan for expectations.
Map<String, Object?> _summary(PlacementPlan plan) => {
  'commit': [for (final d in plan.commitNow) '${d.taskId}:${d.site.wireName}'],
  'tentative': [
    for (final e in plan.tentative.entries) '${e.key}:${e.value.site.wireName}',
  ],
  'blocked': plan.blockedTaskIds,
  'binding': plan.bindingConstraint,
};

void main() {
  final hybridConfig = _config(gateway: true);
  late PlanRig rig;

  setUp(() => rig = PlanRig());
  tearDown(() => rig.verify());

  group('every baseline', () {
    test('has a stable name', () {
      expect(
        [for (final p in rig.policies(hybridConfig)) p.name],
        ['always_local', 'always_cloud', 'static_rules'],
      );
    });

    test('commits only ready tasks and keeps the rest tentative', () {
      final context = _context(sites: _Sites.localOnly, config: hybridConfig);
      for (final policy in rig.policies(hybridConfig)) {
        final plan = policy.plan(context);
        if (policy.name == 'always_cloud') continue;
        expect(
          [for (final d in plan.commitNow) d.taskId],
          ['t1', 't2'],
          reason: policy.name,
        );
        expect(plan.tentative.keys, ['t3'], reason: policy.name);
      }
    });

    test('uses only the remaining tasks, and a running dependency keeps its consumer tentative', () {
      final plan = rig
          .wrap(AlwaysLocal(hybridConfig))
          .plan(
            _context(
              sites: _Sites.localOnly,
              config: hybridConfig,
              running: {'t1'},
            ),
          );
      expect(_summary(plan), {
        'commit': ['t2:local'],
        'tentative': ['t3:local'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      });
    });

    test('a completed dependency makes its consumer committable', () {
      final plan = rig
          .wrap(AlwaysLocal(hybridConfig))
          .plan(
            _context(
              sites: _Sites.localOnly,
              config: hybridConfig,
              completed: {'t1'},
            ),
          );
      expect(_summary(plan)['commit'], ['t2:local', 't3:local']);
      expect(plan.tentative, isEmpty);
    });

    test('names the plan after the turn and the epoch', () {
      final plan = rig
          .wrap(AlwaysLocal(hybridConfig))
          .plan(_context(sites: _Sites.localOnly, config: hybridConfig));
      expect(plan.planId, 'turn-1#0');
      expect(plan.estimate, isNull);
      expect(plan.runnerUp, isNull);
      expect(plan.relaxedConstraints, isEmpty);
      expect(plan.plansEvaluated, 1);
    });

    test('gives the same plan for the same context', () {
      final context = _context(sites: _Sites.both, config: hybridConfig);
      for (final policy in rig.policies(hybridConfig)) {
        expect(_summary(policy.plan(context)), _summary(policy.plan(context)));
      }
    });

    test('a task with no implementation is blocked with no_options', () {
      final graph = threeTaskGraph();
      final context = contextOf(graph: graph);
      for (final policy in rig.policies(hybridConfig)) {
        final plan = policy.plan(context);
        expect(plan.blockedTaskIds, ['t1', 't2', 't3'], reason: policy.name);
        expect(plan.commitNow, isEmpty);
        expect(plan.bindingConstraint, 'no_options', reason: policy.name);
      }
    });
  });

  group('with a gateway, in a Hybrid turn', () {
    final expected = <(String, _Sites), Map<String, Object?>>{
      ('always_local', _Sites.localOnly): {
        'commit': ['t1:local', 't2:local'],
        'tentative': ['t3:local'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
      ('always_local', _Sites.cloudOnly): {
        'commit': <String>[],
        'tentative': <String>[],
        'blocked': ['t1', 't2', 't3'],
        'binding': 'policy_rule',
      },
      ('always_local', _Sites.both): {
        'commit': ['t1:local', 't2:local'],
        'tentative': ['t3:local'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
      ('always_cloud', _Sites.localOnly): {
        'commit': <String>[],
        'tentative': <String>[],
        'blocked': ['t1', 't2', 't3'],
        'binding': 'policy_rule',
      },
      ('always_cloud', _Sites.cloudOnly): {
        'commit': ['t1:cloud', 't2:cloud'],
        'tentative': ['t3:cloud'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
      ('always_cloud', _Sites.both): {
        'commit': ['t1:cloud', 't2:cloud'],
        'tentative': ['t3:cloud'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
      ('static_rules', _Sites.localOnly): {
        'commit': ['t1:local', 't2:local'],
        'tentative': ['t3:local'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
      ('static_rules', _Sites.cloudOnly): {
        'commit': ['t1:cloud', 't2:cloud'],
        'tentative': ['t3:cloud'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
      // The identification is a vision task, so it goes to the cloud.
      ('static_rules', _Sites.both): {
        'commit': ['t1:cloud', 't2:local'],
        'tentative': ['t3:local'],
        'blocked': <String>[],
        'binding': 'policy_rule',
      },
    };

    for (final MapEntry(key: (name, sites), value: summary)
        in expected.entries) {
      test('$name with ${sites.name} registrations', () {
        final policy = rig
            .policies(hybridConfig)
            .firstWhere((p) => p.name == name);
        final plan = policy.plan(_context(sites: sites, config: hybridConfig));
        expect(_summary(plan), summary);
      });
    }
  });

  group('in a Mobile turn', () {
    final context = _context(
      sites: _Sites.both,
      config: hybridConfig,
      mode: ExecutionMode.mobile,
    );

    test('no baseline ever chooses a cloud option', () {
      for (final sites in _Sites.values) {
        final mobile = _context(
          sites: sites,
          config: hybridConfig,
          mode: ExecutionMode.mobile,
        );
        for (final policy in rig.policies(hybridConfig)) {
          final plan = policy.plan(mobile);
          final sitesChosen = [
            ...plan.commitNow.map((d) => d.site),
            ...plan.tentative.values.map((d) => d.site),
          ];
          expect(
            sitesChosen,
            everyElement(ExecutionSite.local),
            reason: '${policy.name} ${sites.name}',
          );
        }
      }
    });

    test('AlwaysCloud blocks everything and says the mode forbids it', () {
      final plan = rig.wrap(AlwaysCloud(hybridConfig)).plan(context);
      expect(plan.blockedTaskIds, ['t1', 't2', 't3']);
      expect(plan.bindingConstraint, 'gate:mode_forbids');
      expect(
        [for (final r in plan.rejections['t1']!) r.gate],
        [GateCode.modeForbids],
      );
    });

    test(
      'StaticRules falls back to local when its cloud choice is forbidden',
      () {
        final plan = rig.wrap(StaticRules(hybridConfig)).plan(context);
        expect(_summary(plan), {
          'commit': ['t1:local', 't2:local'],
          'tentative': ['t3:local'],
          'blocked': <String>[],
          'binding': 'gate:mode_forbids',
        });
      },
    );
  });

  group('in phase 1, with no gateway', () {
    final phase1 = _config(gateway: false);

    test('AlwaysCloud blocks everything on gateway_not_configured', () {
      final plan = rig
          .wrap(AlwaysCloud(phase1))
          .plan(_context(sites: _Sites.both, config: phase1));
      expect(plan.blockedTaskIds, ['t1', 't2', 't3']);
      expect(plan.bindingConstraint, 'gate:gateway_not_configured');
      expect(plan.rejections['t1']!.single.implId, 'disease.identify-cloud');
    });

    test('StaticRules runs everything locally and explains why', () {
      final plan = rig
          .wrap(StaticRules(phase1))
          .plan(_context(sites: _Sites.both, config: phase1));
      expect(_summary(plan), {
        'commit': ['t1:local', 't2:local'],
        'tentative': ['t3:local'],
        'blocked': <String>[],
        'binding': 'gate:gateway_not_configured',
      });
    });
  });

  group('gates apply to every baseline', () {
    test(
      'a local option that is not ready blocks the task, with the reason',
      () {
        final graph = graphOf({'t1': 'soil.profile'});
        final options =
            PlacementOptionsBuilder(
              registry: placementRegistry([
                impl(
                  'soil.profile',
                  ExecutionSite.local,
                  ready: false,
                  reason: 'model_missing',
                ),
              ]),
              config: hybridConfig,
            ).build(
              graph: graph,
              mode: ExecutionMode.hybrid,
              carriedData: const {},
            );
        final context = contextOf(graph: graph, options: options);
        for (final policy in rig.policies(hybridConfig)) {
          final plan = policy.plan(context);
          expect(plan.blockedTaskIds, ['t1'], reason: policy.name);
          expect(plan.rejections['t1']!.single.gate, GateCode.modelMissing);
        }
        expect(
          rig.wrap(AlwaysLocal(hybridConfig)).plan(context).bindingConstraint,
          'gate:model_missing',
        );
      },
    );

    test('a blocked task does not stop an independent task', () {
      final graph = graphOf({'t1': 'soil.profile', 't2': 'disease.lookup'});
      final options = PlacementOptionsBuilder(
        registry: placementRegistry([
          impl('soil.profile', ExecutionSite.local, ready: false),
          impl('disease.lookup', ExecutionSite.local),
        ]),
        config: hybridConfig,
      ).build(graph: graph, mode: ExecutionMode.hybrid, carriedData: const {});
      final plan = rig
          .wrap(AlwaysLocal(hybridConfig))
          .plan(contextOf(graph: graph, options: options));
      expect(plan.blockedTaskIds, ['t1']);
      expect([for (final d in plan.commitNow) d.taskId], ['t2']);
    });
  });

  group('cached evidence', () {
    // Two weather tasks, the second needing the first, so one is committed and
    // one is tentative.
    final graph = graphOf(
      {'t1': 'weather.forecast', 't2': 'weather.forecast'},
      dependencies: {
        't2': {'t1'},
      },
    );

    PlacementPlan run({
      PlacementConfig? config,
      Map<String, Duration> age = const {},
      List<ExecutionSite> sites = const [ExecutionSite.local],
      PlacementPolicy Function(PlacementConfig)? policy,
    }) {
      final used = config ?? hybridConfig;
      final options = PlacementOptionsBuilder(
        registry: placementRegistry([
          for (final site in sites) impl('weather.forecast', site),
        ]),
        config: used,
      ).build(graph: graph, mode: ExecutionMode.hybrid, carriedData: const {});
      return rig
          .wrap(policy?.call(used) ?? AlwaysLocal(used))
          .plan(contextOf(graph: graph, options: options, evidenceAge: age));
    }

    test(
      'an unknown age is a recorded concession for each task that uses it',
      () {
        final plan = run();
        expect([for (final d in plan.commitNow) d.taskId], ['t1']);
        expect(plan.tentative.keys, ['t2']);
        expect(plan.relaxedConstraints, [
          'cached_evidence:t1',
          'cached_evidence:t2',
        ]);
        expect(rig.sink.records.last['relaxed'], [
          'cached_evidence:t1',
          'cached_evidence:t2',
        ]);
      },
    );

    test('evidence known to be fresh needs no concession', () {
      final plan = run(
        age: {'t1': const Duration(hours: 1), 't2': const Duration(hours: 6)},
      );
      expect(plan.relaxedConstraints, isEmpty);
      expect(rig.sink.records.last['relaxed'], isEmpty);
    });

    test('stale evidence is a concession only for the stale task', () {
      final plan = run(
        age: {'t1': const Duration(hours: 9), 't2': Duration.zero},
      );
      expect(plan.relaxedConstraints, ['cached_evidence:t1']);
    });

    test('without permission for cached data the task is blocked, with no concession', () {
      final json = placementConfigJson();
      final weather = (json['operations']! as Map)['weather.forecast']! as Map;
      (weather['freshness']! as Map)['cachedAllowedWithFlag'] = false;
      final plan = run(config: PlacementConfig.fromJson(json));
      expect(plan.blockedTaskIds, ['t1', 't2']);
      expect(plan.relaxedConstraints, isEmpty);
      expect(plan.rejections['t1']!.single.gate, GateCode.staleEvidence);
    });

    test('a task placed in the cloud needs no concession', () {
      final plan = run(
        sites: [ExecutionSite.local, ExecutionSite.cloud],
        policy: AlwaysCloud.new,
      );
      expect([for (final d in plan.commitNow) d.site], [ExecutionSite.cloud]);
      expect(plan.relaxedConstraints, isEmpty);
    });
  });

  group('StaticRules', () {
    PlacementPlan run({
      ResourceSnapshot? snapshot,
      _Sites sites = _Sites.both,
    }) => rig
        .wrap(StaticRules(hybridConfig))
        .plan(_context(sites: sites, config: hybridConfig, snapshot: snapshot));

    List<String> chosen(PlacementPlan plan) => [
      ...plan.commitNow.map((d) => '${d.taskId}:${d.site.wireName}'),
      ...plan.tentative.entries.map((e) => '${e.key}:${e.value.site.wireName}'),
    ];

    final cases = <(String, ResourceSnapshot, List<String>)>[
      (
        'a low battery, not charging, prefers the cloud',
        healthySnapshot(battery: 0.19),
        ['t1:cloud', 't2:cloud', 't3:cloud'],
      ),
      (
        'exactly the low-battery level does not',
        healthySnapshot(battery: 0.20),
        ['t1:cloud', 't2:local', 't3:local'],
      ),
      (
        'a low battery while charging stays local',
        healthySnapshot(battery: 0.15, charging: true),
        ['t1:cloud', 't2:local', 't3:local'],
      ),
      (
        'an unknown battery does not count as low',
        healthySnapshot(battery: null, charging: true),
        ['t1:cloud', 't2:local', 't3:local'],
      ),
      (
        'an unknown charging state does not count as not charging',
        healthySnapshot(battery: 0.15, charging: null),
        ['t1:cloud', 't2:local', 't3:local'],
      ),
    ];
    for (final (name, snapshot, expected) in cases) {
      test(name, () {
        expect(chosen(run(snapshot: snapshot)), expected);
      });
    }

    test('a down link sends even the vision task local, and says why', () {
      final plan = run(snapshot: healthySnapshot(link: LinkState.down));
      expect(chosen(plan), ['t1:local', 't2:local', 't3:local']);
      expect(plan.bindingConstraint, 'gate:link_down');
    });

    test(
      'a critical battery removes local options and the cloud takes over',
      () {
        final plan = run(snapshot: healthySnapshot(battery: 0.05));
        expect(chosen(plan), ['t1:cloud', 't2:cloud', 't3:cloud']);
        expect(plan.rejections['t2']!.single.gate, GateCode.batteryCritical);
      },
    );

    test('with a down link and a critical battery everything is blocked', () {
      final plan = run(
        snapshot: healthySnapshot(battery: 0.05, link: LinkState.down),
      );
      expect(plan.blockedTaskIds, ['t1', 't2', 't3']);
      expect(plan.commitNow, isEmpty);
    });
  });

  test('over random situations, no baseline picks a gated option or an unready task', () {
    const seed = 20261215;
    final random = Random(seed);
    final lanes = [
      ExecutionLane.deterministic,
      ExecutionLane.slm,
      ExecutionLane.vision,
    ];
    final ops = [
      'disease.identify',
      'soil.profile',
      'weather.forecast',
      'synthesis.compose',
    ];
    T pick<T>(List<T> values) => values[random.nextInt(values.length)];
    T? maybe<T>(T value) => random.nextInt(5) == 0 ? null : value;

    for (var i = 0; i < 300; i++) {
      final reason = 'seed $seed, iteration $i';
      final specs = <ImplSpec>[
        for (final op in ops) ...[
          if (random.nextBool())
            impl(
              op,
              ExecutionSite.local,
              lane: pick(lanes),
              ready: random.nextInt(4) != 0,
            ),
          if (random.nextBool())
            impl(op, ExecutionSite.cloud, ready: random.nextInt(4) != 0),
        ],
      ];
      final taskOps = {for (var t = 1; t <= 4; t++) 't$t': ops[t - 1]};
      final completed = {
        for (final id in ['t1', 't2'])
          if (random.nextInt(3) == 0) id,
      };
      final graph = graphOf(
        taskOps,
        dependencies: {
          't3': {'t1'},
          't4': {'t2', 't3'},
        },
        completed: completed,
        running: {
          for (final id in ['t3'])
            if (random.nextInt(6) == 0 && !completed.contains(id)) id,
        },
      );
      final mode = pick([ExecutionMode.mobile, ExecutionMode.hybrid]);
      final snapshot = healthySnapshot(
        battery: maybe(random.nextDouble() * 0.5),
        charging: maybe(random.nextBool()),
        thermal: maybe(pick(ThermalLevel.values)),
        memory: maybe(random.nextInt(3000000000)),
        link: maybe(pick(LinkState.values)),
        rtt: maybe(random.nextDouble() * 3000),
        failure: maybe(random.nextDouble()),
      );
      final options = PlacementOptionsBuilder(
        registry: placementRegistry(specs),
        config: hybridConfig,
      ).build(graph: graph, mode: mode, carriedData: {SensitiveData.location});
      final context = contextOf(
        graph: graph,
        options: options,
        snapshot: snapshot,
        mode: mode,
        evidenceAge: {
          if (random.nextBool()) 't3': Duration(hours: random.nextInt(12)),
        },
        sharing: SharingPolicy(allowLocation: random.nextBool()),
      );

      for (final policy in rig.policies(hybridConfig)) {
        final plan = policy.plan(context);
        final placed = [...plan.commitNow, ...plan.tentative.values];
        for (final decision in placed) {
          final option = context.options[decision.taskId]!.singleWhere(
            (o) => o.implId == decision.implId,
          );
          expect(
            Gates.firstRejection(option, context, hybridConfig),
            isNull,
            reason: '$reason ${policy.name} ${decision.implId}',
          );
          if (mode == ExecutionMode.mobile) {
            expect(decision.site, ExecutionSite.local, reason: reason);
          }
        }
        expect(
          {for (final d in plan.commitNow) d.taskId}
              .difference(graph.readyTaskIds),
          isEmpty,
          reason: '$reason ${policy.name}: committed a task that is not ready',
        );
        expect(
          plan.tentative.keys.toSet().intersection(graph.readyTaskIds),
          isEmpty,
          reason: '$reason ${policy.name}: a ready task was left tentative',
        );
        expect(
          [...placed.map((d) => d.taskId), ...plan.blockedTaskIds]..sort(),
          graph.remainingTaskIds.toList()..sort(),
          reason:
              '$reason ${policy.name}: every remaining task is placed or blocked',
        );
      }
    }
  });
}
