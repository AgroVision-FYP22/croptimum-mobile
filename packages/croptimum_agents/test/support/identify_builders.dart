import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'builders.dart';

const String earlyBlightLabel = 'Tomato___Early_blight';
const String lateBlightLabel = 'Tomato___Late_blight';
const String healthyLabel = 'Tomato___healthy';
const String mitesLabel = 'Tomato___Spider_mites';
const String potatoBlightLabel = 'Potato___Early_blight';

/// What the fake analyzer reports as the model's preprocessing.
const String preprocessingHash =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';

/// A model that scores tomato and potato, and no capsicum.
VisionCoverage makeCoverage({
  String modelId = 'test-model',
  String modelVersion = '1',
}) => VisionCoverage(
  modelId: modelId,
  modelVersion: modelVersion,
  labelsByCrop: {
    Crop.tomato: [earlyBlightLabel, lateBlightLabel, healthyLabel, mitesLabel],
    Crop.potato: [potatoBlightLabel],
  },
);

/// Scores in the order given, which the caller keeps highest first.
List<LabelScore> labelScores(List<(String, double)> pairs) => [
  for (final (label, score) in pairs)
    LabelScore(visualLabel: label, score: score),
];

/// The subjects a tomato leaf can be, keyed by classifier label.
Map<String, Subject> tomatoSubjects() => {
  earlyBlightLabel: subject(),
  lateBlightLabel: subject(id: 'TOM_LATE_BLIGHT', name: 'Late blight'),
  healthyLabel: subject(id: 'TOM_HEALTHY', name: 'Healthy', isHealthy: true),
  mitesLabel: subject(
    id: 'TOM_SPIDER_MITES',
    name: 'Spider mites',
    isPest: true,
  ),
  potatoBlightLabel: subject(
    id: 'POT_EARLY_BLIGHT',
    crop: Crop.potato,
    name: 'Early blight',
  ),
};

/// A well-formed photo reference; the fake analyzer never reads its bytes.
ArtifactRef makePhoto() => ArtifactRef(
  id: 'photo-1',
  sha256: 'b' * 64,
  mime: 'image/jpeg',
  bytes: 1000,
);

/// An identify request; pass `photo: false` or a `null` crop to leave one out,
/// and `extra` to add or replace a port.
TaskRequest identifyRequest({
  bool photo = true,
  String? crop = 'tomato',
  String op = 'disease.identify',
  Map<String, TaskInput> extra = const {},
}) => TaskRequest(
  correlation: Correlation(
    turnId: 'turn-1',
    revision: 1,
    taskId: 't1',
    attempt: 1,
    requestId: 'req-1',
    op: op,
    site: ExecutionSite.local,
    implId: 'disease.identify.local.v1',
  ),
  inputs: {
    if (photo) 'photo': ArtifactInput(makePhoto()),
    if (crop != null) 'crop': TextInput(crop),
    ...extra,
  },
  deadlineAt: DateTime.utc(2026, 12, 15, 10),
  locale: 'en',
);

/// A distinction between two subjects, in the order given.
Distinction makeDistinction(
  String a,
  String b, {
  String text = 'Early blight has rings; late blight has water-soaked edges.',
}) => Distinction(subjectA: a, subjectB: b, text: text, source: source());
