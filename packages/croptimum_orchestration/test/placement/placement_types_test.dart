import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../support/placement_samples.dart';

void main() {
  group('OptionEstimate', () {
    test('unknown has no values', () {
      final estimate = OptionEstimate.unknown();
      expect(estimate.meanLatencyMs, isNull);
      expect(estimate.quality, isNull);
      expect(estimate.peakMemoryBytes, isNull);
    });

    test('rejects negative values, a bad quality and p90 below the mean', () {
      expect(() => OptionEstimate(meanLatencyMs: -1), throwsArgumentError);
      expect(() => OptionEstimate(energyMj: -1), throwsArgumentError);
      expect(() => OptionEstimate(bytes: -1), throwsArgumentError);
      expect(() => OptionEstimate(peakMemoryBytes: -1), throwsArgumentError);
      expect(() => OptionEstimate(quality: 1.1), throwsArgumentError);
      expect(() => OptionEstimate(quality: double.nan), throwsArgumentError);
      expect(
        () => OptionEstimate(meanLatencyMs: 100, p90LatencyMs: 99),
        throwsArgumentError,
      );
      expect(OptionEstimate(meanLatencyMs: 100, p90LatencyMs: 100), isNotNull);
    });
  });

  group('Budgets', () {
    test('remaining deadline is the deadline less elapsed time', () {
      expect(
        Budgets(deadlineMs: 30000, elapsedMs: 4000).remainingDeadlineMs,
        26000,
      );
      expect(Budgets(elapsedMs: 4000).remainingDeadlineMs, isNull);
    });

    test('rejects negative values and omits unset limits from JSON', () {
      expect(() => Budgets(energyMj: -1), throwsArgumentError);
      expect(() => Budgets(elapsedMs: -1), throwsArgumentError);
      expect(Budgets(dataBytes: 5).toJson(), {'dataBytes': 5, 'elapsedMs': 0});
    });
  });

  group('ImplementationOption', () {
    test('exposes sensitive data only when it has some', () {
      expect(option().exposesSensitiveData, isFalse);
      expect(
        option(
          site: ExecutionSite.cloud,
          sensitiveData: {SensitiveData.photo},
        ).exposesSensitiveData,
        isTrue,
      );
    });

    test('rejects availability that belongs to another implementation', () {
      expect(
        () => ImplementationOption(
          taskId: 't1',
          implId: 'a',
          site: ExecutionSite.local,
          lane: ExecutionLane.deterministic,
          estimate: OptionEstimate.unknown(),
          availability: Availability(
            implId: 'b',
            generation: 0,
            ready: true,
            observedAt: DateTime.utc(2026),
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('PlacementContext', () {
    final graph = graphOf({'t1': 'disease.lookup'});

    test('refuses a cloud-owned turn', () {
      expect(
        () => contextOf(graph: graph, mode: ExecutionMode.cloud),
        throwsArgumentError,
      );
    });

    test('refuses options listed under another task or an unknown task', () {
      expect(
        () => contextOf(
          graph: graph,
          options: {
            't1': [option(taskId: 't2')],
          },
        ),
        throwsArgumentError,
      );
      expect(
        () => contextOf(
          graph: graph,
          options: {
            't2': [option(taskId: 't2')],
          },
        ),
        throwsArgumentError,
      );
      expect(
        () => contextOf(graph: graph, evidenceAge: {'t2': Duration.zero}),
        throwsArgumentError,
      );
    });
  });

  group('PlacementDecision and PlacementPlan', () {
    test(
      'a decision omits an unset threshold and needs a planned escalation',
      () {
        final decision = PlacementDecision(
          taskId: 't1',
          implId: 'a',
          site: ExecutionSite.local,
        );
        expect(decision.toJson(), {
          'taskId': 't1',
          'implId': 'a',
          'site': 'local',
          'escalationPlanned': false,
        });
        expect(
          () => PlacementDecision(
            taskId: 't1',
            implId: 'a',
            site: ExecutionSite.local,
            escalationThreshold: 0.7,
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'a plan refuses a task that is placed twice or both placed and blocked',
      () {
        PlacementDecision decision(String id) => PlacementDecision(
          taskId: id,
          implId: 'x',
          site: ExecutionSite.local,
        );
        PlacementPlan build({
          List<PlacementDecision> commit = const [],
          Map<String, PlacementDecision> tentative = const {},
          List<String> blocked = const [],
        }) => PlacementPlan(
          planId: 'p',
          commitNow: commit,
          tentative: tentative,
          bindingConstraint: 'policy_rule',
          blockedTaskIds: blocked,
          rejections: const {},
        );
        expect(
          () => build(commit: [decision('t1'), decision('t1')]),
          throwsArgumentError,
        );
        expect(
          () => build(
            commit: [decision('t1')],
            tentative: {'t1': decision('t1')},
          ),
          throwsArgumentError,
        );
        expect(
          () => build(commit: [decision('t1')], blocked: ['t1']),
          throwsArgumentError,
        );
        expect(build(commit: [decision('t1')], blocked: ['t2']), isNotNull);
      },
    );
  });

  test('gate codes have stable wire names', () {
    expect(
      {for (final c in GateCode.values) c.wireName},
      {
        'mode_forbids',
        'not_ready',
        'model_missing',
        'pack_missing',
        'memory',
        'thermal',
        'battery_critical',
        'stale_evidence',
        'gateway_not_configured',
        'link_down',
        'link_slow',
        'link_unreliable',
        'privacy',
      },
    );
  });

  test(
    'sensitive data decodes by wire name and follows the sharing policy',
    () {
      expect(SensitiveData.fromWire('photo', r'$'), SensitiveData.photo);
      expect(
        () => SensitiveData.fromWire('face', r'$.x'),
        throwsA(isA<DecodeException>()),
      );
      const onlyPhoto = SharingPolicy(allowPhotoUpload: true);
      expect(SensitiveData.photo.allowedBy(onlyPhoto), isTrue);
      expect(SensitiveData.location.allowedBy(onlyPhoto), isFalse);
      expect(SensitiveData.history.allowedBy(onlyPhoto), isFalse);
    },
  );

  test('replan triggers have the wire names of methodology A6.1', () {
    expect(
      [for (final t in ReplanTrigger.values) t.wireName],
      [
        'tasks_ready',
        'task_outcome',
        'link_change',
        'device_change',
        'judge_revise',
        'escalation',
      ],
    );
  });
}
