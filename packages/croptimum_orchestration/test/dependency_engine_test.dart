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
          reads: [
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
        ConsumedInputVersion(key: 'date', version: 1, digest: 'd1'),
      ];
      final soilReads = [
        ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
        ConsumedInputVersion(key: 'weather', version: 1, digest: 'w1'),
      ];
      final diseaseReads = [
        ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
        ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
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
            currentInputVersions: {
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
          ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
          ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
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
          currentInputVersions: {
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
          currentInputVersions: {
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
        reads: [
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
            currentInputVersions: {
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

    test('a changed slot that no task consumes affects nothing and is not an error', () {
      final previousPlan = validatedPlan();
      final nextPlan = validatedPlan(revision: 2);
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
            reads: [
              ConsumedInputVersion(key: 'date', version: 1, digest: 'd1'),
            ],
          ),
          'soil': succeededResult(
            previousPlan,
            'soil',
            reads: [
              ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
              ConsumedInputVersion(key: 'weather', version: 1, digest: 'w1'),
            ],
          ),
          'disease': succeededResult(
            previousPlan,
            'disease',
            reads: [
              ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
              ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
            ],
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
            changedInputSlots: const {'location'},
            currentInputVersions: {
              'date': ConsumedInputVersion(
                key: 'date',
                version: 1,
                digest: 'd1',
              ),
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
              'weather': ConsumedInputVersion(
                key: 'weather',
                version: 1,
                digest: 'w1',
              ),
            },
            now: DateTime.utc(2026, 12, 16),
          );
      expect(impact.affectedTaskIds, isEmpty);
      expect(impact.reusableResults.keys, {'weather', 'soil', 'disease'});
    });

    test('reuses a result carried forward more than one revision deep', () {
      final rev1 = validatedPlan();
      final rev2 = validatedPlan(revision: 2);
      final rev3 = validatedPlan(revision: 3);
      // Revision 2 exposes disease's revision-1 result (carried forward).
      final snapshot = snapshotFor(
        rev2,
        states: const {'disease': TaskState.succeeded},
        results: {
          'disease': succeededResult(
            rev1,
            'disease',
            revision: 1,
            reads: [
              ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
              ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
            ],
          ),
        },
      );
      final impact =
          DependencyEngine(
            plan: rev3,
            catalog: catalogFor(rev3.turn),
          ).analyzeCorrection(
            previousSnapshot: snapshot,
            previousTurn: rev2.turn,
            changedInputSlots: const {'date'},
            currentInputVersions: {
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
      expect(impact.reusableResults.keys, contains('disease'));
      expect(impact.rejectedResults.keys, isNot(contains('disease')));
    });

    test('rejects reuse when the result is not the one the previous revision exposes', () {
      final rev1 = validatedPlan();
      final rev2 = validatedPlan(revision: 2);
      final rev3 = validatedPlan(revision: 3);
      final reads = [
        ConsumedInputVersion(key: 'crop', version: 1, digest: 'c1'),
        ConsumedInputVersion(key: 'topic', version: 1, digest: 't1'),
      ];
      final base = snapshotFor(
        rev2,
        states: const {'disease': TaskState.succeeded},
        results: {
          'disease': succeededResult(
            rev1,
            'disease',
            revision: 1,
            reads: reads,
          ),
        },
      );
      // The record claims revision 2 produced the active result, but the
      // accepted result is from revision 1: inconsistent lineage.
      final snapshot = WorkflowSnapshot(
        turnId: base.turnId,
        revision: base.revision,
        sequence: base.sequence,
        tasks: [
          for (final record in base.tasks)
            TaskRecordSnapshot(
              taskId: record.taskId,
              state: record.state,
              dependencies: record.dependencies,
              consumedInputs: record.consumedInputs,
              activeResultRevision: record.taskId == 'disease'
                  ? 2
                  : record.activeResultRevision,
            ),
        ],
        acceptedResults: base.acceptedResults,
      );
      expect(
        () => DependencyEngine(plan: rev3, catalog: catalogFor(rev3.turn))
            .analyzeCorrection(
              previousSnapshot: snapshot,
              previousTurn: rev2.turn,
              changedInputSlots: const {'date'},
              currentInputVersions: {for (final r in reads) r.key: r},
              now: DateTime.utc(2026, 12, 16),
            ),
        throwsArgumentError,
        reason: 'inconsistent snapshots are a contract violation',
      );
    });

    test('reports claimed and running tasks as in flight, never terminal', () {
      final plan = validatedPlan();
      final engine = DependencyEngine(
        plan: plan,
        catalog: catalogFor(plan.turn),
      );
      for (final state in [TaskState.dispatching, TaskState.running]) {
        final assessment = engine.assess(
          snapshotFor(
            plan,
            states: {'weather': TaskState.failed, 'disease': state},
          ),
        );
        expect(assessment.inFlightTaskIds, ['disease']);
        expect(assessment.readyTaskIds, isEmpty);
        expect(assessment.isTerminal, isFalse);
      }
      final settled = engine.assess(
        snapshotFor(
          plan,
          states: const {
            'weather': TaskState.failed,
            'disease': TaskState.succeeded,
          },
          results: {'disease': succeededResult(plan, 'disease')},
        ),
      );
      expect(settled.inFlightTaskIds, isEmpty);
      expect(settled.isTerminal, isTrue);
    });
  });
}
