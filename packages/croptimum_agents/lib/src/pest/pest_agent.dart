import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';

import '../safety/restricted_pesticides.dart';

final class PestAgent {
  const PestAgent(this._vision, this._knowledge);

  static const maxQuestionLength = 240;
  static const maxNameLength = 100;
  final PestVision _vision;
  final PestKnowledge _knowledge;

  Future<PestResult> identify(PestIdentifyRequest request) async {
    if (request.photo.reference.isEmpty ||
        request.question.length > maxQuestionLength) {
      return PestResult(status: PestStatus.invalidInput);
    }
    final result = await _vision.classify(request.photo);
    final failure = result.failure;
    if (failure != null) {
      return PestResult(
        status: switch (failure) {
          PestVisionFailure.unsuitablePhoto => PestStatus.unsuitablePhoto,
          PestVisionFailure.unavailable => PestStatus.unavailable,
          PestVisionFailure.failed => PestStatus.failed,
        },
      );
    }
    if (result.candidates.isEmpty) {
      return PestResult(status: PestStatus.failed);
    }
    final candidates = result.candidates;
    final lead = candidates.first;
    if (result.similarity < .30) {
      return PestResult(
        status: PestStatus.noCloseMatch,
        candidates: candidates,
      );
    }
    if (lead.score < .50 ||
        result.closestClassId != lead.id ||
        result.agreement < 6) {
      return PestResult(status: PestStatus.uncertain, candidates: candidates);
    }
    try {
      final evidence = _quotable(
        await _knowledge.byClass(lead.id, request.question),
      );
      return PestResult(
        status: PestStatus.identified,
        candidates: candidates,
        evidence: evidence?.classId == lead.id ? evidence : null,
        evidenceGap: _gap(evidence, lead.id),
      );
    } on PestKnowledgeFailure {
      // A knowledge failure still leaves a supported visual finding.
      return PestResult(
        status: PestStatus.identified,
        candidates: candidates,
        evidenceGap: PestEvidenceGap.retrievalFailed,
      );
    }
  }

  Future<PestResult> lookup(PestLookupRequest request) async {
    final name = request.name.trim();
    if (name.isEmpty ||
        name.length > maxNameLength ||
        request.question.length > maxQuestionLength) {
      return PestResult(status: PestStatus.invalidInput);
    }
    try {
      final result = await _knowledge.byName(name, request.question);
      final evidence = _quotable(result.evidence);
      return PestResult(
        status: !result.nameFound
            ? PestStatus.nameNotFound
            : evidence == null || evidence.passages.isEmpty
            ? PestStatus.evidenceMissing
            : PestStatus.guidance,
        evidence: evidence,
        evidenceGap: result.nameFound ? _gap(evidence) : null,
      );
    } on PestKnowledgeFailure catch (error) {
      return PestResult(
        status: error == PestKnowledgeFailure.unavailable
            ? PestStatus.unavailable
            : PestStatus.failed,
      );
    }
  }

  /// Without the passages that name a banned or severely restricted pesticide.
  /// The profiles are international and do not follow Sri Lankan rules.
  static PestEvidence? _quotable(PestEvidence? evidence) {
    if (evidence == null) return null;
    return PestEvidence(
      classId: evidence.classId,
      label: evidence.label,
      document: evidence.document,
      packVersion: evidence.packVersion,
      retrievedAt: evidence.retrievedAt,
      passages: evidence.passages.where(
        (passage) => !namesRestrictedPesticide(passage.text),
      ),
    );
  }

  PestEvidenceGap? _gap(PestEvidence? evidence, [int? expectedId]) {
    if (evidence == null) return PestEvidenceGap.missingProfile;
    if (expectedId != null && evidence.classId != expectedId) {
      return PestEvidenceGap.retrievalFailed;
    }
    return evidence.passages.isEmpty ? PestEvidenceGap.noPassages : null;
  }
}
