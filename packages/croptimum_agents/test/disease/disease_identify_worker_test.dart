import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/builders.dart';
import '../support/identify_builders.dart';
import '../support/identify_rig.dart';

/// Gate thresholds from an expert, to reach the `ok` status.
final _calibrated = DiseaseGateConfig(
  acceptMin: 0.70,
  marginMin: 0.20,
  rejectBelow: 0.40,
  calibrated: true,
);

const _version = 'disease.identify.local.v1+test-model@1+0.1.0';

void main() {
  group('an accepted disease', () {
    test(
      'returns candidates, guidance claims and the model evidence',
      () async {
        final rig = IdentifyRig();
        final result = await rig.run();

        expect(result.status, TaskStatus.partial);
        expect(result.implementationVersion, _version);
        final payload = diseaseOf(result);
        expect(payload.gate, DiseaseGate.accepted);
        expect(payload.crop, Crop.tomato);
        expect(
          [for (final c in payload.candidates) (c.subjectId, c.visualLabel)],
          [
            ('TOM_EARLY_BLIGHT', earlyBlightLabel),
            ('TOM_LATE_BLIGHT', lateBlightLabel),
            ('TOM_HEALTHY', healthyLabel),
          ],
        );
        expect(
          [for (final c in payload.candidates) c.score],
          [0.85, 0.10, 0.05],
        );
        expect(
          payload.candidates.every((c) => c.calibrationId == null),
          isTrue,
          reason: 'scores are rankings, so no calibration is claimed',
        );
        expect(payload.symptomIds, isEmpty);
        expect(payload.pestSuspected, isFalse);
        expect(payload.needsInput, isNull);
        expect(payload.discriminator, isNull);

        expect(
          [for (final c in payload.findings) c.id],
          ['c1', 'c2', 'c3', 'c4'],
        );
        expect(payload.findings.map((c) => c.text), [
          'Text of p1.',
          'Text of p2.',
          'Text of p3.',
          'Text of p4.',
        ]);
        expect(
          [for (final e in result.evidence) e.id],
          ['m1', 'e1', 'e2', 'e3', 'e4'],
        );
        expect(
          [for (final c in payload.findings) c.evidenceIds.single],
          ['e1', 'e2', 'e3', 'e4'],
        );
        expect(result.gaps, [DiseaseGaps.uncalibratedScores]);
      },
    );

    test(
      'cites the model as current evidence with its preprocessing',
      () async {
        final rig = IdentifyRig();
        final result = await rig.run();

        final model = result.evidence.first;
        expect(model.id, 'm1');
        expect(model.kind, EvidenceKind.model);
        expect(model.sourceId, 'test-model');
        expect(model.sourceVersion, '1');
        expect(model.locator, preprocessingHash);
        expect(model.freshness, Freshness.current);
        expect(model.retrievedAt, DateTime.utc(2026, 12, 15, 9));
      },
    );

    test('cites guidance as dated evidence from the pack snapshot', () async {
      final rig = IdentifyRig();
      final result = await rig.run();

      final guidance = result.evidence.skip(1);
      expect(guidance.map((e) => e.kind).toSet(), {EvidenceKind.document});
      expect(guidance.map((e) => e.freshness).toSet(), {Freshness.dated});
      expect(guidance.map((e) => e.locator), ['p1', 'p2', 'p3', 'p4']);
      expect(guidance.map((e) => e.retrievedAt).toSet(), {snapshotDate});
    });

    test(
      'asks for symptoms, conditions, prevention and cultural control',
      () async {
        final rig = IdentifyRig();
        await rig.run();

        expect(rig.knowledge.requestedSections, [
          GuidanceSection.symptoms,
          GuidanceSection.conditions,
          GuidanceSection.prevention,
          GuidanceSection.culturalControl,
        ]);
        expect(rig.knowledge.requestedLimit, 6);
        expect(rig.knowledge.askedSubjectId, 'TOM_EARLY_BLIGHT');
      },
    );

    test('scores only the requested crop and reuses the same photo', () async {
      final rig = IdentifyRig();
      await rig.run();

      expect(rig.analyzer.calls, ['coverage', 'assess', 'classify']);
      expect(rig.analyzer.classifiedCrop, Crop.tomato);
      expect(rig.analyzer.assessedPhoto, same(rig.analyzer.classifiedPhoto));
      expect(rig.analyzer.assessedPhoto!.id, 'photo-1');
      expect(rig.knowledge.mappedLabels, [
        earlyBlightLabel,
        lateBlightLabel,
        healthyLabel,
      ]);
    });

    test(
      'is ok when scores are calibrated, the pack reviewed and guidance found',
      () async {
        final rig = IdentifyRig(config: _calibrated);
        final result = await rig.run();

        expect(result.status, TaskStatus.ok);
        expect(result.gaps, isEmpty);
        expect(diseaseOf(result).findings, isNotEmpty);
      },
    );

    test('keeps only the best three candidates of many', () async {
      final rig = IdentifyRig();
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.85),
        (lateBlightLabel, 0.06),
        (healthyLabel, 0.05),
        (mitesLabel, 0.04),
      ]);
      final result = await rig.run();

      expect(diseaseOf(result).candidates, hasLength(3));
      expect(rig.knowledge.mappedLabels, hasLength(3));
    });

    test('is partial with a gap when the pack has no guidance', () async {
      final rig = IdentifyRig(config: _calibrated);
      rig.knowledge.rows = [];
      final result = await rig.run();

      expect(result.status, TaskStatus.partial);
      expect(result.gaps, [DiseaseGaps.guidanceMissing]);
      final payload = diseaseOf(result);
      expect(payload.gate, DiseaseGate.accepted);
      expect(payload.findings, isEmpty);
      expect(result.evidence.map((e) => e.id), ['m1']);
    });

    test('marks guidance from an unreviewed pack', () async {
      final rig = IdentifyRig(
        config: _calibrated,
        pack: makePack(reviewStatus: ReviewStatus.unreviewed),
      );
      final result = await rig.run();

      expect(result.status, TaskStatus.partial);
      expect(result.gaps, [DiseaseGaps.unreviewedSource]);
    });

    test(
      'lists every gap, specific ones before the uncalibrated one',
      () async {
        final rig = IdentifyRig(
          pack: makePack(reviewStatus: ReviewStatus.unreviewed),
        );
        final result = await rig.run();

        expect(result.gaps, [
          DiseaseGaps.unreviewedSource,
          DiseaseGaps.uncalibratedScores,
        ]);
      },
    );
  });

  group('an accepted healthy leaf', () {
    IdentifyRig healthy({DiseaseGateConfig? config, PackInfo? pack}) {
      final rig = IdentifyRig(config: config, pack: pack);
      rig.analyzer.scores = labelScores([
        (healthyLabel, 0.9),
        (earlyBlightLabel, 0.07),
        (lateBlightLabel, 0.03),
      ]);
      return rig;
    }

    test('has no guidance and does not look any up', () async {
      final rig = healthy();
      final result = await rig.run();

      final payload = diseaseOf(result);
      expect(payload.gate, DiseaseGate.accepted);
      expect(payload.candidates.first.subjectId, 'TOM_HEALTHY');
      expect(payload.findings, isEmpty);
      expect(payload.pestSuspected, isFalse);
      expect(rig.knowledge.calls, isNot(contains('passages')));
      expect(result.gaps, [DiseaseGaps.uncalibratedScores]);
      expect(result.evidence.map((e) => e.id), ['m1']);
    });

    test('is ok when calibrated, even from an unreviewed pack', () async {
      final rig = healthy(
        config: _calibrated,
        pack: makePack(reviewStatus: ReviewStatus.unreviewed),
      );
      final result = await rig.run();

      expect(result.status, TaskStatus.ok);
      expect(result.gaps, isEmpty);
    });
  });

  group('an accepted pest', () {
    test('suspects a pest and attaches no disease guidance', () async {
      final rig = IdentifyRig(config: _calibrated);
      rig.analyzer.scores = labelScores([
        (mitesLabel, 0.9),
        (earlyBlightLabel, 0.07),
        (healthyLabel, 0.03),
      ]);
      final result = await rig.run();

      final payload = diseaseOf(result);
      expect(payload.gate, DiseaseGate.accepted);
      expect(payload.pestSuspected, isTrue);
      expect(payload.findings, isEmpty);
      expect(result.status, TaskStatus.partial);
      expect(result.gaps, [DiseaseGaps.pestSuspected]);
      expect(rig.knowledge.calls, isNot(contains('passages')));
      expect(result.toJson()['payload'], containsPair('pestSuspected', true));
    });
  });

  group('an uncertain answer', () {
    IdentifyRig uncertain() {
      final rig = IdentifyRig();
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.5),
        (lateBlightLabel, 0.4),
        (healthyLabel, 0.1),
      ]);
      return rig;
    }

    test('carries the written distinction between the top two', () async {
      final rig = uncertain();
      rig.knowledge.distinctions = [
        makeDistinction('TOM_EARLY_BLIGHT', 'TOM_LATE_BLIGHT'),
      ];
      final result = await rig.run();

      final payload = diseaseOf(result);
      expect(payload.gate, DiseaseGate.uncertain);
      expect(rig.knowledge.askedDistinction, (
        'TOM_EARLY_BLIGHT',
        'TOM_LATE_BLIGHT',
      ));
      expect(payload.findings, isEmpty);
      final claim = payload.discriminator!;
      expect(claim.text, contains('rings'));
      final evidence = result.evidence.firstWhere(
        (e) => e.id == claim.evidenceIds.single,
      );
      expect(evidence.kind, EvidenceKind.document);
      expect(evidence.freshness, Freshness.dated);
      expect(evidence.locator, 'distinction:TOM_EARLY_BLIGHT:TOM_LATE_BLIGHT');
      expect(result.status, TaskStatus.partial);
      expect(result.gaps, [
        DiseaseGaps.lowConfidence,
        DiseaseGaps.uncalibratedScores,
      ]);
      expect(rig.knowledge.calls, isNot(contains('passages')));
    });

    test('accepts a distinction stored in the other order', () async {
      final rig = uncertain();
      rig.knowledge.distinctionOverride = makeDistinction(
        'TOM_LATE_BLIGHT',
        'TOM_EARLY_BLIGHT',
      );
      final result = await rig.run();

      expect(diseaseOf(result).discriminator, isNotNull);
    });

    test('has no discriminator when the pack has no distinction', () async {
      final rig = uncertain();
      final result = await rig.run();

      expect(diseaseOf(result).discriminator, isNull);
      expect(result.gaps, contains(DiseaseGaps.lowConfidence));
      expect(result.evidence.map((e) => e.id), ['m1']);
    });

    test('flags an unreviewed distinction', () async {
      final rig = IdentifyRig(
        config: _calibrated,
        pack: makePack(reviewStatus: ReviewStatus.unreviewed),
      );
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.5),
        (lateBlightLabel, 0.4),
      ]);
      rig.knowledge.distinctions = [
        makeDistinction('TOM_EARLY_BLIGHT', 'TOM_LATE_BLIGHT'),
      ];
      final result = await rig.run();

      expect(result.gaps, [
        DiseaseGaps.lowConfidence,
        DiseaseGaps.unreviewedSource,
      ]);
    });

    test(
      'does not ask for a distinction when both map to one subject',
      () async {
        final rig = uncertain();
        rig.knowledge.subjectsByLabel[lateBlightLabel] = subject();
        final result = await rig.run();

        expect(rig.knowledge.calls, isNot(contains('distinction')));
        final payload = diseaseOf(result);
        expect(payload.gate, DiseaseGate.uncertain);
        expect(payload.discriminator, isNull);
        expect(payload.candidates.map((c) => c.subjectId).take(2), [
          'TOM_EARLY_BLIGHT',
          'TOM_EARLY_BLIGHT',
        ]);
      },
    );

    test('a degraded photo caps a confident answer at uncertain', () async {
      final rig = IdentifyRig();
      rig.analyzer.assessment = ImageAssessment(
        quality: ImageQuality.degraded,
        reasons: [ImageIssue.blurred],
      );
      final result = await rig.run();

      expect(diseaseOf(result).gate, DiseaseGate.uncertain);
      expect(result.gaps, [
        DiseaseGaps.lowConfidence,
        DiseaseGaps.photoQualityLow,
        DiseaseGaps.uncalibratedScores,
      ]);
      expect(rig.knowledge.calls, isNot(contains('passages')));
    });

    test('a degraded photo adds the quality gap to a low score too', () async {
      final rig = IdentifyRig(config: _calibrated);
      rig.analyzer.assessment = ImageAssessment(
        quality: ImageQuality.degraded,
        reasons: [ImageIssue.tooDark, ImageIssue.blurred],
      );
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.3),
        (lateBlightLabel, 0.2),
      ]);
      final result = await rig.run();

      expect(diseaseOf(result).gate, DiseaseGate.outOfScope);
      expect(result.gaps, [
        DiseaseGaps.lowConfidence,
        DiseaseGaps.photoQualityLow,
      ]);
    });

    test('a photo that is ok has no quality gap, however unsure', () async {
      final rig = uncertain();
      final result = await rig.run();

      expect(result.gaps, isNot(contains(DiseaseGaps.photoQualityLow)));
    });

    test(
      'a rejected photo has no quality gap, only the request for another',
      () async {
        final rig = IdentifyRig();
        rig.analyzer.assessment = ImageAssessment(
          quality: ImageQuality.rejected,
          reasons: [ImageIssue.blurred],
        );
        final result = await rig.run();

        expect(result.gaps, isNot(contains(DiseaseGaps.photoQualityLow)));
      },
    );

    test(
      'a pest as the unsure top guess adds the pest gap, not the flag',
      () async {
        final rig = IdentifyRig();
        rig.analyzer.scores = labelScores([
          (mitesLabel, 0.5),
          (earlyBlightLabel, 0.4),
          (healthyLabel, 0.1),
        ]);
        final result = await rig.run();

        final payload = diseaseOf(result);
        expect(payload.gate, DiseaseGate.uncertain);
        expect(payload.pestSuspected, isFalse);
        expect(result.toJson()['payload'], isNot(contains('pestSuspected')));
        expect(payload.findings, isEmpty);
        expect(result.gaps, [
          DiseaseGaps.lowConfidence,
          DiseaseGaps.pestSuspected,
          DiseaseGaps.uncalibratedScores,
        ]);
        expect(rig.knowledge.calls, isNot(contains('passages')));
      },
    );

    test('a pest as the second guess adds no pest gap', () async {
      final rig = IdentifyRig();
      rig.analyzer.scores = labelScores([
        (earlyBlightLabel, 0.5),
        (mitesLabel, 0.4),
        (healthyLabel, 0.1),
      ]);
      final result = await rig.run();

      expect(result.gaps, isNot(contains(DiseaseGaps.pestSuspected)));
    });

    test('a pest top guess below the reject score adds no pest gap', () async {
      final rig = IdentifyRig();
      rig.analyzer.scores = labelScores([
        (mitesLabel, 0.3),
        (earlyBlightLabel, 0.25),
      ]);
      final result = await rig.run();

      expect(diseaseOf(result).gate, DiseaseGate.outOfScope);
      expect(result.gaps, isNot(contains(DiseaseGaps.pestSuspected)));
    });

    test('a single-label crop with a middling score is uncertain', () async {
      final rig = IdentifyRig();
      rig.analyzer.scores = labelScores([(potatoBlightLabel, 0.6)]);
      final result = await rig.run(request: identifyRequest(crop: 'potato'));

      final payload = diseaseOf(result);
      expect(payload.crop, Crop.potato);
      expect(payload.gate, DiseaseGate.uncertain);
      expect(payload.candidates.single.subjectId, 'POT_EARLY_BLIGHT');
      expect(rig.knowledge.calls, isNot(contains('distinction')));
    });
  });

  group('out of scope', () {
    test(
      'a low top score keeps the candidates and gives no guidance',
      () async {
        final rig = IdentifyRig();
        rig.analyzer.scores = labelScores([
          (earlyBlightLabel, 0.3),
          (lateBlightLabel, 0.25),
          (healthyLabel, 0.2),
        ]);
        final result = await rig.run();

        final payload = diseaseOf(result);
        expect(payload.gate, DiseaseGate.outOfScope);
        expect(payload.candidates, hasLength(3));
        expect(payload.findings, isEmpty);
        expect(payload.needsInput, isNull);
        expect(result.status, TaskStatus.partial);
        expect(result.gaps, [
          DiseaseGaps.lowConfidence,
          DiseaseGaps.uncalibratedScores,
        ]);
        expect(rig.knowledge.calls, isNot(contains('passages')));
        expect(rig.knowledge.calls, isNot(contains('distinction')));
      },
    );

    test(
      'a crop the model does not cover is a visible gap, not an error',
      () async {
        final rig = IdentifyRig(config: _calibrated);
        final result = await rig.run(
          request: identifyRequest(crop: 'capsicum'),
        );

        expect(result.status, TaskStatus.partial);
        expect(result.error, isNull);
        final payload = diseaseOf(result);
        expect(payload.gate, DiseaseGate.outOfScope);
        expect(payload.candidates, isEmpty);
        expect(payload.needsInput, isNull);
        expect(result.gaps, [DiseaseGaps.unsupportedCrop]);
        expect(result.evidence, isEmpty);
        expect(rig.analyzer.calls, ['coverage']);
        expect(result.implementationVersion, _version);
      },
    );

    for (final issue in ImageIssue.values) {
      test(
        'a rejected photo (${issue.wireName}) asks for another photo',
        () async {
          final rig = IdentifyRig();
          rig.analyzer.assessment = ImageAssessment(
            quality: ImageQuality.rejected,
            reasons: [issue],
          );
          final result = await rig.run();

          expect(result.status, TaskStatus.partial);
          final payload = diseaseOf(result);
          expect(payload.gate, DiseaseGate.outOfScope);
          expect(payload.needsInput, NeedsInput.photo);
          expect(payload.candidates, isEmpty);
          expect(payload.findings, isEmpty);
          expect(result.gaps, [
            DiseaseGaps.photoNeeded,
            DiseaseGaps.uncalibratedScores,
          ]);
          expect(rig.analyzer.calls, ['coverage', 'assess']);
          expect(rig.knowledge.calls, ['packInfo']);
        },
      );
    }

    test(
      'a calibrated config adds no uncalibrated gap to a rejected photo',
      () async {
        final rig = IdentifyRig(config: _calibrated);
        rig.analyzer.assessment = ImageAssessment(
          quality: ImageQuality.rejected,
          reasons: [ImageIssue.tooDark],
        );
        final result = await rig.run();

        expect(result.gaps, [DiseaseGaps.photoNeeded]);
      },
    );
  });

  group('the version string', () {
    test('names the model and the pack once both have answered', () async {
      final rig = IdentifyRig();
      final result = await rig.run();

      expect(
        result.implementationVersion,
        'disease.identify.local.v1+test-model@1+0.1.0',
      );
    });

    test('is plain when the request fails validation', () async {
      final rig = IdentifyRig();
      final result = await rig.run(request: identifyRequest(photo: false));

      expect(result.implementationVersion, 'disease.identify.local.v1');
    });

    test('has the model but not the pack when the pack fails', () async {
      final rig = IdentifyRig();
      rig.knowledge.packInfoError = PortException(
        PortErrorCode.unavailable,
        'gone',
      );
      final result = await rig.run();

      expect(
        result.implementationVersion,
        'disease.identify.local.v1+test-model@1',
      );
    });
  });

  group('capabilities', () {
    test('describe a local vision operation over a photo and a crop', () {
      final capabilities = IdentifyRig().worker.capabilities;

      expect(capabilities.agent, 'disease');
      expect(capabilities.op, 'disease.identify');
      expect(capabilities.implId, 'disease.identify.local.v1');
      expect(capabilities.site, ExecutionSite.local);
      expect(capabilities.lane, ExecutionLane.vision);
      expect(capabilities.ports, {'photo': 'artifact', 'crop': 'text'});
      expect(capabilities.requiredPorts, {'photo', 'crop'});
      expect(capabilities.payloadType, 'Disease');
      expect(capabilities.requiredModels, ['test-model']);
      expect(capabilities.requiredPacks, ['croptimum.disease']);
      expect(capabilities.supportsCancel, isTrue);
    });
  });
}
