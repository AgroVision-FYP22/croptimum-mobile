import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../fakes/fake_disease_knowledge.dart';
import '../fakes/fake_leaf_image_analyzer.dart';
import '../fakes/recording_diagnostic_sink.dart';
import '../support/builders.dart';
import '../support/identify_builders.dart';
import '../support/weather_support.dart' show testNow;

/// Test names and aliases. Like the real pack, a name is found by its whole
/// alias, and otherwise by any alias that holds all of its words.
final aliases = <Subject, List<String>>{
  subject(): ['early blight', 'alternaria blight', 'target spot disease'],
  subject(id: 'TOM_LATE_BLIGHT', name: 'Late blight'): [
    'late blight',
    'phytophthora blight',
  ],
  subject(id: 'TOM_YLCV', name: 'Tomato yellow leaf curl virus'): [
    'tomato yellow leaf curl virus',
    'yellow leaf curl',
    'tylcv',
  ],
  subject(id: 'TOM_MOSAIC', name: 'Tomato mosaic virus'): [
    'tomato mosaic virus',
    'mosaic virus',
  ],
  subject(id: 'TOM_LEAF_SPOT', name: 'Septoria leaf spot'): [
    'septoria leaf spot',
    'leaf spot',
  ],
  subject(id: 'TOM_FUSARIUM', name: 'Fusarium wilt'): ['fusarium wilt'],
  subject(id: 'TOM_HEALTHY', name: 'Healthy', isHealthy: true): ['no blight'],
  subject(id: 'POT_LATE_BLIGHT', crop: Crop.potato, name: 'Late blight'): [
    'late blight',
  ],
};

/// The pack fake with names that depend on what was asked.
final class NamedDiseaseKnowledge implements DiseaseKnowledge {
  NamedDiseaseKnowledge([FakeDiseaseKnowledge? rest])
    : rest = rest ?? (packFake());

  final FakeDiseaseKnowledge rest;
  final List<String> topics = [];

  @override
  Future<SubjectResolution> resolve(String topic, Crop crop) async {
    topics.add(topic);
    rest.onResolve?.call();
    if (rest.resolveError case final error?) throw error;
    final ofCrop = aliases.entries.where((entry) => entry.key.crop == crop);
    var found = [
      for (final MapEntry(:key, :value) in ofCrop)
        if (value.contains(topic)) key,
    ];
    if (found.isEmpty) {
      found = [
        for (final MapEntry(:key, :value) in ofCrop)
          if (value.any(
            (alias) => topic.split(' ').every(alias.split(' ').contains),
          ))
            key,
      ];
    }
    return switch (found) {
      [] => const NotFound(),
      [final one] => Resolved(one),
      _ => Ambiguous(found.take(Ambiguous.maxSubjects).toList()),
    };
  }

  @override
  Future<PackInfo> packInfo() => rest.packInfo();

  @override
  Future<Subject?> subjectForVisualLabel(String visualLabel) =>
      rest.subjectForVisualLabel(visualLabel);

  @override
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  }) => rest.passages(
    subjectId: subjectId,
    crop: crop,
    sections: sections,
    limit: limit,
  );

  @override
  Future<Distinction?> distinction(String subjectA, String subjectB) =>
      rest.distinction(subjectA, subjectB);

  @override
  Future<List<Treatment>> treatments({
    required String subjectId,
    required Crop crop,
  }) => rest.treatments(subjectId: subjectId, crop: crop);
}

Treatment spray(
  String product, {
  List<String>? actives,
  String subjectId = 'TOM_EARLY_BLIGHT',
  String? remarks = 'At most three times a season.',
  String? vectorOf,
}) => Treatment(
  subjectId: subjectId,
  crop: Crop.tomato,
  product: product,
  actives: actives ?? [product],
  dilutionPer16L: '20 g',
  intervalDays: '7-10',
  preHarvestDays: '05',
  remarks: remarks,
  vectorOf: vectorOf,
  source: source(id: 'book'),
);

FakeDiseaseKnowledge packFake({
  ReviewStatus reviewStatus = ReviewStatus.unreviewed,
}) =>
    FakeDiseaseKnowledge(
        pack: makePack(reviewStatus: reviewStatus),
        rows: [
          passage('p1', body: 'Brown spots\nwith rings on old leaves.'),
          passage(
            'p2',
            section: GuidanceSection.culturalControl,
            body: 'Remove and burn infected leaves.',
          ),
          passage(
            'p3',
            section: GuidanceSection.prevention,
            body: 'Rotate with a crop of another family.',
          ),
        ],
      )
      ..subjectsByLabel = tomatoSubjects()
      ..distinctions = [makeDistinction('TOM_EARLY_BLIGHT', 'TOM_LATE_BLIGHT')];

/// The agent's parts, with fakes a test can change.
final class DiseaseRig {
  DiseaseRig({this.hasModel = true, this.gateConfig, LeafPhotoResolver? photos})
    : photos = photos ?? ((_) async => makePhoto());

  final bool hasModel;
  final DiseaseGateConfig? gateConfig;
  final LeafPhotoResolver photos;
  final FakeDiseaseKnowledge pack = packFake();
  late final NamedDiseaseKnowledge knowledge = NamedDiseaseKnowledge(pack);
  final FakeLeafImageAnalyzer analyzer = FakeLeafImageAnalyzer();
  final RecordingDiagnosticSink diagnostics = RecordingDiagnosticSink();

  late final DiseaseServices services = DiseaseServices(
    knowledge: knowledge,
    diagnostics: diagnostics,
    photoCheck: hasModel
        ? LeafPhotoCheck(
            analyzer: analyzer,
            photos: photos,
            preprocessingHash: preprocessingHash,
            gateConfig: gateConfig,
          )
        : null,
  );

  AgentRegistration get registration =>
      diseaseRegistration(services: services, clock: () => testNow);

  Future<TaskOutcome> run(TaskInvocation request) =>
      registration.runner.run(request);
}

TaskInvocation diseaseInvocation(
  OperationId operation,
  Map<String, TypedValue> inputs, {
  Future<void>? cancellation,
  Duration budget = const Duration(seconds: 30),
}) => TaskInvocation(
  correlation: TaskCorrelation(
    turnId: 'turn-1',
    revision: 1,
    taskId: 'disease-1',
    invocationId: 'invocation-1',
    requestId: 'request-1',
    attempt: 1,
    operationId: operation,
    implementationId: operation == diseaseIdentifyOperation
        ? diseaseIdentifyImplementationId
        : diseaseLookupImplementationId,
    site: ExecutionSite.local,
    inputDigest: 'digest',
    contractVersion: 1,
    policyVersion: 'policy-1',
  ),
  inputs: inputs,
  reads: [ConsumedInputVersion(key: 'crop', version: 1, digest: 'd')],
  deadline: testNow.add(budget),
  locale: 'en-LK',
  cancellation: cancellation ?? Completer<void>().future,
);

TaskInvocation photoTask({
  String photo = '/photos/leaf.jpg',
  String crop = 'tomato',
  String? question,
  Future<void>? cancellation,
  Duration budget = const Duration(seconds: 30),
}) => diseaseInvocation(
  diseaseIdentifyOperation,
  {
    'photo': TypedValue(type: photoValueType, value: photo),
    'crop': TypedValue(type: cropValueType, value: crop),
    if (question != null)
      'question': TypedValue(type: questionValueType, value: question),
  },
  cancellation: cancellation,
  budget: budget,
);

TaskInvocation nameTask(
  String question, {
  String crop = 'tomato',
  Future<void>? cancellation,
  Duration budget = const Duration(seconds: 30),
}) => diseaseInvocation(
  diseaseLookupOperation,
  {
    'question': TypedValue(type: questionValueType, value: question),
    'crop': TypedValue(type: cropValueType, value: crop),
  },
  cancellation: cancellation,
  budget: budget,
);
