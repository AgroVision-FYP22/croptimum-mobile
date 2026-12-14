import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The candidate in `candidate.json`.
Candidate sampleCandidate({
  String subjectId = 'TOM_EARLY_BLIGHT',
  String visualLabel = 'Tomato___Early_blight',
  double score = 0.5,
}) => Candidate(
  subjectId: subjectId,
  visualLabel: visualLabel,
  score: score,
  calibrationId: 'cal-1',
);

/// The two candidates in `disease_payload.json`.
List<Candidate> sampleCandidates() => [
  sampleCandidate(),
  sampleCandidate(
    subjectId: 'TOM_LATE_BLIGHT',
    visualLabel: 'Tomato___Late_blight',
    score: 0.25,
  ),
];

/// A claim backed by the sample evidence.
Claim claimNamed(String id, {String evidenceId = 'ev-1'}) =>
    Claim(id: id, text: 'Claim $id.', evidenceIds: [evidenceId]);

/// The payload in `disease_payload.json`.
DiseasePayload sampleDiseasePayload() => DiseasePayload(
  crop: Crop.tomato,
  candidates: sampleCandidates(),
  gate: DiseaseGate.uncertain,
  findings: [claimNamed('c1')],
  pestSuspected: true,
  discriminator: claimNamed('c2'),
);

/// The payload in `guidance_payload.json`.
GuidancePayload sampleGuidancePayload() => GuidancePayload(
  subjectId: 'TOM_EARLY_BLIGHT',
  crop: Crop.tomato,
  sections: [GuidanceSection.symptoms, GuidanceSection.culturalControl],
  passageIds: ['p1', 'p2'],
  findings: [claimNamed('c1'), claimNamed('c2')],
);
