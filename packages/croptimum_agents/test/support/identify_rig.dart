import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../fakes/fake_disease_knowledge.dart';
import '../fakes/fake_leaf_image_analyzer.dart';
import '../fakes/recording_diagnostic_sink.dart';
import 'builders.dart';
import 'identify_builders.dart';

/// A worker wired to fakes that behave like a healthy model and pack, so a
/// test changes only what it is about.
///
/// By default the photo is `ok`, the model is sure of early blight, and the
/// pack has guidance in four sections for it.
final class IdentifyRig {
  IdentifyRig({DiseaseGateConfig? config, PackInfo? pack})
    : analyzer = FakeLeafImageAnalyzer(
        scores: labelScores([
          (earlyBlightLabel, 0.85),
          (lateBlightLabel, 0.10),
          (healthyLabel, 0.05),
        ]),
      ),
      knowledge = FakeDiseaseKnowledge(
        pack: pack,
        rows: [
          passage('p1', section: GuidanceSection.symptoms),
          passage('p2', section: GuidanceSection.conditions),
          passage('p3', section: GuidanceSection.prevention),
          passage('p4', section: GuidanceSection.culturalControl),
        ],
      ),
      sink = RecordingDiagnosticSink() {
    knowledge.subjectsByLabel = tomatoSubjects();
    worker = DiseaseIdentifyWorker(
      analyzer: analyzer,
      knowledge: knowledge,
      diagnostics: sink,
      modelId: 'test-model',
      preprocessingHash: preprocessingHash,
      gateConfig: config,
    );
  }

  final FakeLeafImageAnalyzer analyzer;
  final FakeDiseaseKnowledge knowledge;
  final RecordingDiagnosticSink sink;
  late final DiseaseIdentifyWorker worker;

  /// Runs [request] (an ordinary tomato request by default) and checks that the
  /// result is a valid contract object.
  Future<TaskResult> run({TaskRequest? request, TestContext? context}) async {
    final result = await worker.executeTask(
      request ?? identifyRequest(),
      (context ?? TestContext()).context,
    );
    expectContractValid(result);
    return result;
  }

  /// Every port call made, in order, across both ports.
  List<String> get calls => [...analyzer.calls, ...knowledge.calls];
}

/// The `Disease` payload of a result that has one.
DiseasePayload diseaseOf(TaskResult result) =>
    result.payload! as DiseasePayload;
