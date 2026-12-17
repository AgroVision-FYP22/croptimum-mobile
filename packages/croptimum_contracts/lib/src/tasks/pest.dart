final class PestPhoto {
  const PestPhoto(this.reference);
  final String reference;
}

final class PestIdentifyRequest {
  const PestIdentifyRequest({required this.photo, this.question = ''});
  final PestPhoto photo;
  final String question;
}

final class PestLookupRequest {
  const PestLookupRequest({required this.name, this.question = ''});
  final String name;
  final String question;
}

enum PestStatus {
  identified,
  guidance,
  uncertain,
  noCloseMatch,
  unsuitablePhoto,
  nameNotFound,
  evidenceMissing,
  invalidInput,
  unavailable,
  failed,
}

final class PestCandidate {
  const PestCandidate({
    required this.id,
    required this.label,
    required this.groupOnly,
    required this.score,
  });

  /// Zero-based IP102 ID shared with the Croptimum cloud registry.
  final int id;
  final String label;
  final bool groupOnly;

  /// Uncalibrated classifier score.
  final double score;
}

final class PestPassage {
  const PestPassage({
    required this.id,
    required this.section,
    required this.text,
  });
  final int id;
  final String section;
  final String text;
}

final class PestEvidence {
  PestEvidence({
    required this.classId,
    required this.label,
    required this.document,
    required this.packVersion,
    required this.retrievedAt,
    required Iterable<PestPassage> passages,
  }) : passages = List.unmodifiable(passages);

  final int classId;
  final String label;
  final String document;
  final String packVersion;
  final DateTime retrievedAt;
  final List<PestPassage> passages;
}

enum PestEvidenceGap { missingProfile, noPassages, retrievalFailed }

final class PestResult {
  PestResult({
    required this.status,
    Iterable<PestCandidate> candidates = const [],
    this.evidence,
    this.evidenceGap,
  }) : candidates = List.unmodifiable(candidates);

  final PestStatus status;
  final List<PestCandidate> candidates;
  final PestEvidence? evidence;
  final PestEvidenceGap? evidenceGap;
}
