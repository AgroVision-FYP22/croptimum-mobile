import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:test/test.dart';

import '../support/weather_support.dart';
import 'pest_support.dart';

void main() {
  PestTaskRunner runnerFor(PestAgent agent) =>
      PestTaskRunner(agent: agent, clock: () => testNow);

  PestFinding findingOf(TaskOutcome result) =>
      result.payload!.value as PestFinding;

  group('identification', () {
    test(
      'a supported photo is a complete result with two kinds of evidence',
      () async {
        final agent = agentWith(
          confident(),
          FakeKnowledge(byClassResult: blackCutwormEvidence()),
        );

        final result = await runnerFor(agent).run(identifyRequest());

        expect(result.status, TaskResultStatus.succeeded);
        expect(result.gaps, isEmpty);
        expect(findingOf(result).pestName, 'black cutworm');
        expect(findingOf(result).lead!.id, 18);
        expect(result.evidence.map((e) => (e.id, e.kind)), [
          (pestModelEvidenceId, EvidenceKind.model),
          (pestDocumentEvidenceId, EvidenceKind.document),
        ]);
      },
    );

    test(
      'the classifier evidence is current and says its score is only a ranking',
      () async {
        final agent = agentWith(
          confident(),
          FakeKnowledge(byClassResult: blackCutwormEvidence()),
        );

        final model = (await runnerFor(agent).run(identifyRequest()))
            .evidence
            .first;

        expect(model.freshness, Freshness.current);
        expect(model.uncertainty, 'uncalibrated_score');
        expect(model.issuedAt, testNow);
        expect(model.validUntil, testNow.add(pestModelValidity));
      },
    );

    test('the guidance evidence keeps the pack version and its date', () async {
      final agent = agentWith(
        confident(),
        FakeKnowledge(byClassResult: blackCutwormEvidence()),
      );

      final document = (await runnerFor(agent).run(identifyRequest()))
          .evidence
          .last;

      expect(document.sourceVersion, 'pest-pack-1');
      expect(document.sourceId, 'black_cutworm_profile');
      expect(document.retrievedAt, DateTime.utc(2026, 12, 1));
      expect(document.locator, 'class/18');
      expect(document.sha256, hasLength(64));
    });

    test('the digest is the canonical digest of the finding', () async {
      final agent = agentWith(
        confident(),
        FakeKnowledge(byClassResult: blackCutwormEvidence()),
      );

      final result = await runnerFor(agent).run(identifyRequest());

      expect(
        result.outputDigest,
        canonicalDigest(findingOf(result).toCanonical()),
      );
    });

    test('a supported photo with no guidance is partial and says so', () async {
      final agent = agentWith(confident(), FakeKnowledge());

      final result = await runnerFor(agent).run(identifyRequest());

      expect(result.status, TaskResultStatus.partial);
      expect(result.gaps, [gapPestEvidenceMissing]);
      expect(result.evidence.map((e) => e.kind), [EvidenceKind.model]);
    });

    test(
      'a photo that does not clearly match is partial, with possibilities',
      () async {
        final result = await runnerFor(agentWith(unsure(), FakeKnowledge()))
            .run(identifyRequest());

        expect(result.status, TaskResultStatus.partial);
        expect(result.gaps, [gapPestUncertain]);
        expect(findingOf(result).isUncertain, isTrue);
        expect(findingOf(result).pestName, isNull);
        expect(findingOf(result).candidates, hasLength(4));
      },
    );

    test(
      'a photo far from anything known is partial, with no classifier evidence',
      () async {
        final result = await runnerFor(
          agentWith(farFromAnything(), FakeKnowledge()),
        ).run(identifyRequest());

        expect(result.status, TaskResultStatus.partial);
        expect(result.gaps, [gapPestNoCloseMatch]);
        expect(result.evidence, isEmpty);
      },
    );
  });

  group('lookup by name', () {
    test('a known pest with guidance is complete', () async {
      final agent = agentWith(
        confident(),
        FakeKnowledge(
          byNameResult: PestNamedEvidence(
            nameFound: true,
            evidence: blackCutwormEvidence(),
          ),
        ),
      );

      final result = await runnerFor(agent).run(lookupRequest());

      expect(result.status, TaskResultStatus.succeeded);
      expect(findingOf(result).status, PestStatus.guidance);
      expect(findingOf(result).pestName, 'black cutworm');
      expect(result.evidence.single.kind, EvidenceKind.document);
    });

    test('a known pest with no passages is partial', () async {
      final agent = agentWith(
        confident(),
        FakeKnowledge(byNameResult: const PestNamedEvidence(nameFound: true)),
      );

      final result = await runnerFor(agent).run(lookupRequest());

      expect(result.status, TaskResultStatus.partial);
      expect(result.gaps, [gapPestEvidenceMissing]);
    });
  });

  group('failures', () {
    Future<TaskOutcome> failing(PestAgent agent, TaskInvocation request) =>
        runnerFor(agent).run(request);

    test('an unsuitable photo is invalid input, not retryable', () async {
      final result = await failing(
        agentWith(
          const PestVisionResult.rejected(PestVisionFailure.unsuitablePhoto),
          FakeKnowledge(),
        ),
        identifyRequest(),
      );

      expect(result.status, TaskResultStatus.failed);
      expect(result.failure!.code, TaskFailureCode.invalidInput);
      expect(result.failure!.retryable, isFalse);
      expect(result.payload, isNull);
      expect(result.outputDigest, isNull);
    });

    test('a name the pack does not have is a gap, not a failure', () async {
      final result = await failing(
        agentWith(confident(), FakeKnowledge()),
        lookupRequest(name: 'whitefly'),
      );

      expect(result.status, TaskResultStatus.partial);
      expect(result.failure, isNull);
      expect(result.gaps, [gapPestEvidenceMissing]);
      expect(result.evidence, isEmpty);
      expect(findingOf(result).status, PestStatus.nameNotFound);
      expect(findingOf(result).pestName, isNull);
    });

    test('an unavailable classifier is retryable and leaves a gap', () async {
      final result = await failing(
        agentWith(
          const PestVisionResult.rejected(PestVisionFailure.unavailable),
          FakeKnowledge(),
        ),
        identifyRequest(),
      );

      expect(result.failure!.code, TaskFailureCode.unavailable);
      expect(result.failure!.retryable, isTrue);
      expect(result.gaps, [gapPestUnavailable]);
    });

    test('a classifier that failed is a bad result, not retryable', () async {
      final result = await failing(
        agentWith(
          const PestVisionResult.rejected(PestVisionFailure.failed),
          FakeKnowledge(),
        ),
        identifyRequest(),
      );

      expect(result.failure!.code, TaskFailureCode.badResult);
      expect(result.failure!.retryable, isFalse);
    });

    test('a long question is cut, and the pest is still answered', () async {
      for (final question in ['x' * 500, 'thrips on onion ' * 40]) {
        final result = await failing(
          agentWith(
            confident(),
            FakeKnowledge(byClassResult: blackCutwormEvidence()),
          ),
          identifyRequest(question: question),
        );

        expect(result.status, TaskResultStatus.succeeded);
      }
    });
  });

  group('input checks', () {
    final runner = runnerFor(agentWith(confident(), FakeKnowledge()));

    test('a missing or mistyped photo is invalid', () async {
      for (final request in [
        pestRequest('pest.identify'),
        pestRequest(
          'pest.identify',
          inputs: {
            'photo': const TypedValue(type: questionValueType, value: 'x'),
          },
        ),
        identifyRequest(photo: ''),
      ]) {
        final result = await runner.run(request);

        expect(result.failure!.code, TaskFailureCode.invalidInput);
      }
    });

    test('a missing name is invalid', () async {
      final result = await runner.run(pestRequest('pest.lookup'));

      expect(result.failure!.code, TaskFailureCode.invalidInput);
    });

    test('another operation is unsupported', () async {
      final result = await runner.run(pestRequest('soil.assess'));

      expect(result.failure!.code, TaskFailureCode.unsupported);
    });

    test('an expired deadline never calls the agent', () async {
      final vision = FakeVision(confident());
      final result =
          await PestTaskRunner(
            agent: PestAgent(vision, FakeKnowledge()),
            clock: () => testNow,
          ).run(
            pestRequest(
              'pest.identify',
              inputs: {
                'photo': const TypedValue(type: photoValueType, value: 'a'),
              },
              deadline: testNow,
            ),
          );

      expect(result.failure!.code, TaskFailureCode.timeout);
      expect(vision.calls, 0);
    });

    test('cancellation returns a cancelled result', () async {
      final cancel = Completer<void>();
      final slow = _SlowVision();
      final running =
          PestTaskRunner(
            agent: PestAgent(slow, FakeKnowledge()),
            clock: () => testNow,
          ).run(
            pestRequest(
              'pest.identify',
              inputs: {
                'photo': const TypedValue(type: photoValueType, value: 'a'),
              },
              cancellation: cancel.future,
            ),
          );
      cancel.complete();

      final result = await running;

      expect(result.status, TaskResultStatus.cancelled);
      expect(result.failure!.code, TaskFailureCode.cancelled);
    });

    test('an optional question is passed through', () async {
      final knowledge = _RecordingKnowledge();
      final result = await PestTaskRunner(
        agent: PestAgent(FakeVision(confident()), knowledge),
        clock: () => testNow,
      ).run(identifyRequest(question: 'What damage does it cause?'));

      expect(result.status, isNot(TaskResultStatus.failed));
      expect(knowledge.question, 'What damage does it cause?');
    });
  });
}

class _SlowVision implements PestVision {
  @override
  Future<PestVisionResult> classify(PestPhoto photo) =>
      Completer<PestVisionResult>().future;
}

class _RecordingKnowledge extends FakeKnowledge {
  String? question;

  @override
  Future<PestEvidence?> byClass(int classId, String question) async {
    this.question = question;
    return blackCutwormEvidence();
  }
}
