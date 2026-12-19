import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';
import 'package:crypto/crypto.dart';

/// The real parts of the disease agent, connected the way the app will connect
/// them: the LiteRT classifier, the SQLite pack and both workers, registered in
/// an [AgentRegistry].
///
/// The app is the composition root (AGENTS.md section 4), so this lives here
/// and no package imports it. It is for developer checks, not for the UI; M16
/// reuses it to wire the app.
final class DiseaseWiring {
  DiseaseWiring._({
    required this.registry,
    required this.knowledge,
    required this.manifest,
    required this.analyzer,
    required this.diagnostics,
    required this._pack,
    required this._engine,
  });

  /// The registry both disease operations are registered in, then sealed.
  final AgentRegistry registry;

  /// The real pack reader.
  final DiseaseKnowledge knowledge;

  /// The model manifest the analyzer follows.
  final VisionManifest manifest;

  /// The real classifier.
  final TfliteLeafImageAnalyzer analyzer;

  /// What the workers reported as unexpected.
  final CollectingDiagnosticSink diagnostics;

  final DiseasePack _pack;
  final LiteRtInferenceEngine _engine;
  int _requests = 0;

  /// Opens the pack and loads the model, checking both against their manifests.
  ///
  /// [modelDir] holds the converted models; [packDir] the built pack and its
  /// `manifest.json`; [modelManifestPath] is `ml/disease_classifier/manifest.json`.
  /// Throws `PortException` for a pack that is missing or does not match its
  /// manifest, and [StateError] for a model file that does not match its.
  static Future<DiseaseWiring> open({
    required String modelDir,
    required String packDir,
    required String modelManifestPath,
  }) async {
    final manifest = VisionManifest.parse(
      await File(modelManifestPath).readAsString(),
    );
    final modelFile = manifest.modelFile;
    final modelBytes = await File(
      '$modelDir${Platform.pathSeparator}${modelFile.file}',
    ).readAsBytes();
    if (!modelFile.matches(modelBytes)) {
      throw StateError('${modelFile.file} does not match the model manifest');
    }

    final pack = await DiseasePack.open(
      '$packDir${Platform.pathSeparator}disease_pack.sqlite',
      '$packDir${Platform.pathSeparator}manifest.json',
    );
    final engine = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () async => modelBytes,
    );
    try {
      final knowledge = SqliteDiseaseKnowledge(pack);
      final crops = await cropsForVisualLabels(
        knowledge,
        manifest.labelToVisualLabel.values,
      );
      final analyzer = TfliteLeafImageAnalyzer(
        manifest: manifest,
        cropByVisualLabel: crops,
        store: const FileArtifactStore(),
        decoder: const FlutterImageDecoder(),
        engine: engine,
      );
      final diagnostics = CollectingDiagnosticSink();
      final registry = AgentRegistry(clock: SystemClock());
      await registerDiseaseWorkers(
        registry,
        knowledge: knowledge,
        analyzer: analyzer,
        preprocessingHash: analyzer.preprocessingHash,
        diagnostics: diagnostics,
      );
      registry.seal();
      return DiseaseWiring._(
        registry: registry,
        knowledge: knowledge,
        manifest: manifest,
        analyzer: analyzer,
        diagnostics: diagnostics,
        pack: pack,
        engine: engine,
      );
    } catch (_) {
      await engine.close();
      pack.close();
      rethrow;
    }
  }

  /// Runs [op] with [inputs] through the registry and its worker, as the
  /// executor will, and returns the result.
  Future<TaskResult> run(
    String op,
    Map<String, TaskInput> inputs, {
    Duration budget = const Duration(seconds: 60),
  }) async {
    final found = registry.match(op, allowedSites: {ExecutionSite.local});
    if (found.isEmpty) throw StateError('no local implementation of $op');
    final implementation = found.first;
    final clock = SystemClock();
    final now = clock.nowUtc();
    final request = TaskRequest(
      correlation: Correlation(
        turnId: 'disease-check',
        revision: 1,
        taskId: 't1',
        attempt: 1,
        requestId: 'check-${++_requests}',
        op: op,
        site: ExecutionSite.local,
        implId: implementation.capabilities.implId,
      ),
      inputs: inputs,
      deadlineAt: DateTime.fromMillisecondsSinceEpoch(
        now.millisecondsSinceEpoch + budget.inMilliseconds,
        isUtc: true,
      ),
      locale: 'en',
    );
    return implementation.worker.executeTask(
      request,
      ExecutionContext(
        deadline: Deadline.after(budget, clock),
        cancellation: CancellationSource().token,
        clock: clock,
      ),
    );
  }

  /// The page each cited passage of [subjectId] comes from, by passage ID.
  Future<Map<String, String>> sourceUrls(String subjectId, Crop crop) async {
    final passages = await knowledge.passages(
      subjectId: subjectId,
      crop: crop,
      sections: GuidanceSection.values,
      limit: 1000,
    );
    return {for (final p in passages) p.passageId: p.source.url};
  }

  /// Releases the model and the pack.
  Future<void> close() async {
    await _engine.close();
    _pack.close();
  }
}

/// The crop of each of [visualLabels], from the pack.
///
/// Throws [StateError] naming every label the pack has no subject for. A model
/// that scores a class the pack can't explain must not start silently with
/// that class left out of its crop.
Future<Map<String, Crop>> cropsForVisualLabels(
  DiseaseKnowledge knowledge,
  Iterable<String> visualLabels,
) async {
  final crops = <String, Crop>{};
  final unmapped = <String>[];
  for (final label in visualLabels) {
    final subject = await knowledge.subjectForVisualLabel(label);
    if (subject == null) {
      unmapped.add(label);
    } else {
      crops[label] = subject.crop;
    }
  }
  if (unmapped.isNotEmpty) {
    throw StateError(
      'the pack has no subject for the visual labels: ${unmapped.join(', ')}',
    );
  }
  return crops;
}

/// Photos by path: an artifact's `id` is the file's path.
final class FileArtifactStore implements ArtifactStore {
  /// Creates a store that reads files.
  const FileArtifactStore();

  @override
  Future<Uint8List> read(ArtifactRef ref) async {
    try {
      return await File(ref.id).readAsBytes();
    } on FileSystemException {
      // The path is left out: it can hold the user's name.
      throw PortException(
        PortErrorCode.unavailable,
        'the photo cannot be read',
      );
    }
  }
}

/// A reference to the image at [path], with its real size and digest.
///
/// Throws [ArgumentError] for a file that is not a JPEG, PNG or WebP by name.
Future<ArtifactRef> artifactForFile(String path) async {
  final extension = path.contains('.')
      ? path.substring(path.lastIndexOf('.') + 1).toLowerCase()
      : '';
  final mime = switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => throw ArgumentError('not a .jpg, .png or .webp file: $path'),
  };
  final bytes = await File(path).readAsBytes();
  return ArtifactRef(
    id: path,
    sha256: sha256.convert(bytes).toString(),
    mime: mime,
    bytes: bytes.length,
  );
}

/// Keeps what the workers report so a check can show it.
final class CollectingDiagnosticSink implements DiagnosticSink {
  /// Everything reported so far, in order.
  final List<DiagnosticEntry> entries = [];

  @override
  void report(DiagnosticEntry entry) => entries.add(entry);
}
