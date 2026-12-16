import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

void main() {
  group('DependencyEngine readiness', () {
    final plan = validatedPlan();
    final engine = DependencyEngine(plan: plan, catalog: catalogFor(plan.turn));

    test('releases independent branches while a prerequisite branch waits', () {
      final assessment = engine.assess(snapshotFor(plan));

      expect(assessment.readyTaskIds, containsAll(['weather', 'disease']));
      expect(assessment.readyTaskIds, isNot(contains('soil')));
      expect(assessment.blockedTasks.single.taskId, 'soil');
      expect(assessment.blockedTasks.single.waitingOn, ['weather']);
      expect(assessment.settledGaps, isEmpty);
    });

    test(
      'releases a consumer only after its accepted prerequisite commits',
      () {
        final weather = succeededResult(plan, 'weather');
        final snapshot = snapshotFor(
          plan,
          states: const {'weather': TaskState.succeeded},
          results: {'weather': weather},
        );

        final assessment = engine.assess(snapshot);

        expect(assessment.readyTaskIds, containsAll(['soil', 'disease']));
        expect(assessment.readyTaskIds, isNot(contains('weather')));
      },
    );

    test('reports settled gaps when a prerequisite fails and retains unrelated work', () {
      final snapshot = snapshotFor(
        plan,
        states: const {'weather': TaskState.failed},
      );

      final assessment = engine.assess(snapshot);

      expect(assessment.readyTaskIds, ['disease']);
      expect(assessment.blockedTasks.single, isA<BlockedTask>());
      expect(assessment.blockedTasks.single.taskId, 'soil');
      expect(assessment.blockedTasks.single.settled, isTrue);
      expect(
        assessment.settledGaps.map((gap) => gap.taskId),
        containsAll(['weather', 'soil']),
      );
    });

    test(
      'rejects a snapshot from another revision or a different task graph',
      () {
        expect(
          () => engine.assess(snapshotFor(validatedPlan(revision: 2))),
          throwsArgumentError,
        );
        expect(
          () => engine.assess(
            WorkflowSnapshot(
              turnId: plan.turn.turnId,
              revision: 1,
              sequence: 0,
              tasks: const [],
              acceptedResults: const {},
            ),
          ),
          throwsArgumentError,
        );
      },
    );
  });

  group('DependencyEngine corrections', () {
    test(
      'accepts a validated prior-revision result carried into the new snapshot',
      () {
        final previousPlan = validatedPlan();
        final nextPlan = validatedPlan(revision: 2);
        final diseaseResult = succeededResult(
          previousPlan,
          'disease',
          reads: const [
            ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
            ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
          ],
        );
        final nextSnapshot = snapshotFor(
          nextPlan,
          states: const {'disease': TaskState.succeeded},
          results: {'disease': diseaseResult},
        );
        final assessment = DependencyEngine(
          plan: nextPlan,
          catalog: catalogFor(nextPlan.turn),
        ).assess(nextSnapshot);

        expect(assessment.readyTaskIds, contains('weather'));
        expect(assessment.readyTaskIds, isNot(contains('disease')));
        expect(assessment.blockedTasks.single.taskId, 'soil');
      },
    );

    test('invalidates changed-input descendants once and reuses an independent valid result', () {
      final previousPlan = validatedPlan();
      final nextPlan = validatedPlan(revision: 2);
      final weatherReads = [
        const ConsumedInputVersion(key: 'date', version: 1, digest: 'd1'),
      ];
      final soilReads = [
        const ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
        const ConsumedInputVersion(key: 'weather', version: 1, digest: 'w1'),
      ];
      final diseaseReads = [
        const ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
        const ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
      ];
      final snapshot = snapshotFor(
        previousPlan,
        states: const {
          'weather': TaskState.succeeded,
          'soil': TaskState.succeeded,
          'disease': TaskState.succeeded,
        },
        results: {
          'weather': succeededResult(
            previousPlan,
            'weather',
            reads: weatherReads,
          ),
          'soil': succeededResult(previousPlan, 'soil', reads: soilReads),
          'disease': succeededResult(
            previousPlan,
            'disease',
            reads: diseaseReads,
          ),
        },
      );
      final impact =
          DependencyEngine(
            plan: nextPlan,
            catalog: catalogFor(nextPlan.turn),
          ).analyzeCorrection(
            previousSnapshot: snapshot,
            previousTurn: previousPlan.turn,
            changedInputSlots: const {'date', 'crop'},
            currentInputVersions: const {
              'crop': ConsumedInputVersion(
                key: 'crop',
                version: 1,
                digest: 'c1',
              ),
              'topic': ConsumedInputVersion(
                key: 'topic',
                version: 1,
                digest: 't1',
              ),
            },
            now: DateTime.utc(2026, 12, 16),
          );

      expect(impact.affectedTaskIds, {'weather', 'soil', 'disease'});
      expect(impact.reusableResults, isEmpty);
      expect(impact.rejectedResults.keys, {'weather', 'soil', 'disease'});
    });

    test(
      'reuses unaffected work only when recorded consumed versions still match',
      () {
        final previousPlan = validatedPlan();
        final nextPlan = validatedPlan(revision: 2);
        final reads = [
          const ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
          const ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
        ];
        final snapshot = snapshotFor(
          previousPlan,
          states: const {'disease': TaskState.succeeded},
          results: {
            'disease': succeededResult(previousPlan, 'disease', reads: reads),
          },
        );
        final engine = DependencyEngine(
          plan: nextPlan,
          catalog: catalogFor(nextPlan.turn),
        );

        final unchanged = engine.analyzeCorrection(
          previousSnapshot: snapshot,
          previousTurn: previousPlan.turn,
          changedInputSlots: const {'date'},
          currentInputVersions: const {
            'crop': ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
            'topic': ConsumedInputVersion(
              key: 'topic',
              version: 1,
              digest: 't1',
            ),
          },
          now: DateTime.utc(2026, 12, 16),
        );
        final changed = engine.analyzeCorrection(
          previousSnapshot: snapshot,
          previousTurn: previousPlan.turn,
          changedInputSlots: const {'date'},
          currentInputVersions: const {
            'crop': ConsumedInputVersion(key: 'crop', version: 2, digest: 'c2'),
            'topic': ConsumedInputVersion(
              key: 'topic',
              version: 1,
              digest: 't1',
            ),
          },
          now: DateTime.utc(2026, 12, 16),
        );

        expect(unchanged.reusableResults.keys, {'disease'});
        expect(changed.reusableResults, isEmpty);
        expect(changed.rejectedResults['disease'], contains('input version'));
      },
    );

    test('rejects result reuse when evidence is expired', () {
      final previousPlan = validatedPlan();
      final nextPlan = validatedPlan(revision: 2);
      final base = succeededResult(
        previousPlan,
        'disease',
        reads: const [
          ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
          ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
        ],
      );
      final expiredResult = TaskResult(
        correlation: base.correlation,
        status: base.status,
        payload: base.payload,
        outputDigest: base.outputDigest,
        reads: base.reads,
        evidence: [
          EvidenceReference(
            id: 'e1',
            version: 1,
            taskId: 'disease',
            sourceId: 'source-1',
            sourceVersion: 'v1',
            kind: EvidenceKind.document,
            locator: 'knowledge://source-1',
            sha256: 'digest',
            retrievedAt: DateTime.utc(2026, 12, 1),
            validUntil: DateTime.utc(2026, 12, 10),
            freshness: EvidenceFreshness.expired,
          ),
        ],
        producedAt: base.producedAt,
        implementationVersion: base.implementationVersion,
      );
      final snapshot = snapshotFor(
        previousPlan,
        states: const {'disease': TaskState.succeeded},
        results: {'disease': expiredResult},
      );
      final impact =
          DependencyEngine(
            plan: nextPlan,
            catalog: catalogFor(nextPlan.turn),
          ).analyzeCorrection(
            previousSnapshot: snapshot,
            previousTurn: previousPlan.turn,
            changedInputSlots: const {'date'},
            currentInputVersions: const {
              'crop': ConsumedInputVersion(
                key: 'crop',
                version: 1,
                digest: 'c1',
              ),
              'topic': ConsumedInputVersion(
                key: 'topic',
                version: 1,
                digest: 't1',
              ),
            },
            now: DateTime.utc(2026, 12, 16),
          );

      expect(impact.reusableResults, isEmpty);
      expect(impact.rejectedResults['disease'], contains('evidence'));
    });
  });
}
