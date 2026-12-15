enum EvidenceKind { document, observation, forecast, model, user }

enum EvidenceFreshness { current, dated, expired, unknown }

class EvidenceReference {
  const EvidenceReference({
    required this.id,
    required this.version,
    required this.taskId,
    required this.sourceId,
    required this.sourceVersion,
    required this.kind,
    required this.locator,
    required this.sha256,
    required this.retrievedAt,
    required this.freshness,
    this.issuedAt,
    this.validFrom,
    this.validUntil,
    this.region,
    this.unit,
    this.uncertainty,
  });

  final String id;
  final int version;
  final String taskId;
  final String sourceId;
  final String sourceVersion;
  final EvidenceKind kind;
  final String locator;
  final String sha256;
  final DateTime retrievedAt;
  final DateTime? issuedAt;
  final DateTime? validFrom;
  final DateTime? validUntil;
  final String? region;
  final String? unit;
  final String? uncertainty;
  final EvidenceFreshness freshness;
}
