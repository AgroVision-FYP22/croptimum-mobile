import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The correlation in `correlation.json`.
Correlation sampleCorrelation() => Correlation(
  turnId: '7b1f7a2e-4a53-4a4f-9a0f-0c5b8d1e2f30',
  revision: 1,
  taskId: 't1',
  attempt: 1,
  requestId: '2d9c6b51-9f3a-4c77-8d2e-6a1b0c4e5f60',
  op: 'disease.lookup',
  site: ExecutionSite.local,
  implId: 'disease-lookup-local',
);

/// The reference in `artifact_ref.json`.
ArtifactRef sampleArtifact() => ArtifactRef(
  id: 'photo-1',
  sha256: 'a' * 64,
  mime: 'image/jpeg',
  bytes: 204800,
);

/// The reference in `evidence_reference.json`.
EvidenceReference sampleEvidence({String id = 'ev-1'}) => EvidenceReference(
  id: id,
  sourceId: 'doa-tomato-early-blight',
  sourceVersion: '2026-11',
  kind: EvidenceKind.document,
  locator: 'section:symptoms',
  retrievedAt: DateTime.utc(2026, 11, 30, 8),
  issuedAt: DateTime.utc(2026, 11, 1),
  validUntil: DateTime.utc(2027, 11, 1),
  extract: 'Dark spots with concentric rings on older leaves.',
  freshness: Freshness.dated,
);

/// The claim in `claim.json`.
Claim sampleClaim({List<String> evidenceIds = const ['ev-1']}) => Claim(
  id: 'c-1',
  text: 'Early blight starts on older leaves.',
  evidenceIds: evidenceIds,
);
