import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';

/// Reads the bytes of the photo known by a reference.
typedef PhotoBytes = Future<Uint8List> Function(String reference);

/// What the disease agent runs on, and why a part of it was left out. A part
/// that is simply not installed gives no problem.
typedef DiseaseFiles = ({DiseaseServices? services, List<String> problems});

/// Opens the disease guidance under `<root>/packs/disease` and the photo model
/// under `<root>/models/disease`, each with its `manifest.json`.
///
/// Without usable guidance there is no disease agent. Without a usable model
/// the agent answers named diseases only and says a photo was not checked. The
/// pack stays open for as long as the app runs; the model is loaded with the
/// first photo.
///
/// Installing the guidance adds two lines to the Planner's prompt (ADR 0014),
/// so nothing puts these files on a farmer's phone until that is measured.
Future<DiseaseFiles> openDiseaseFiles(
  String root, {
  required PhotoBytes readPhoto,
  DiagnosticSink diagnostics = const NoDiagnostics(),
}) async {
  String path(String kind, String file) =>
      [root, kind, 'disease', file].join(Platform.pathSeparator);
  final packFile = path('packs', 'disease_pack.sqlite');
  final packManifest = path('packs', 'manifest.json');
  if (!File(packFile).existsSync() || !File(packManifest).existsSync()) {
    return (services: null, problems: const <String>[]);
  }
  final DiseaseKnowledge knowledge;
  try {
    knowledge = SqliteDiseaseKnowledge(
      await DiseasePack.open(packFile, packManifest),
    );
  } on PortException catch (error) {
    return (services: null, problems: ['guidance: $error']);
  }

  final problems = <String>[];
  LeafPhotoCheck? photoCheck;
  final modelManifest = File(path('models', 'manifest.json'));
  if (modelManifest.existsSync()) {
    try {
      photoCheck = await _openPhotoCheck(
        manifestFile: modelManifest,
        modelPath: (file) => path('models', file),
        knowledge: knowledge,
        readPhoto: readPhoto,
      );
    } on Object catch (error) {
      // A damaged model must not take the written guidance away. The type is
      // enough: a message could hold a path.
      problems.add('photo model: ${error.runtimeType}');
    }
  }
  return (
    services: DiseaseServices(
      knowledge: knowledge,
      diagnostics: diagnostics,
      photoCheck: photoCheck,
    ),
    problems: problems,
  );
}

Future<LeafPhotoCheck> _openPhotoCheck({
  required File manifestFile,
  required String Function(String file) modelPath,
  required DiseaseKnowledge knowledge,
  required PhotoBytes readPhoto,
}) async {
  final manifest = VisionManifest.parse(await manifestFile.readAsString());
  final model = File(modelPath(manifest.modelFile.file));
  Future<Uint8List> load() async {
    final bytes = await model.readAsBytes();
    if (!manifest.modelFile.matches(bytes)) {
      throw StateError('the model does not match its manifest');
    }
    return bytes;
  }

  // Checked now, so that a damaged file is never offered; read again on first
  // use, so that its bytes are not held until then.
  await load();
  final analyzer = TfliteLeafImageAnalyzer(
    manifest: manifest,
    cropByVisualLabel: await cropsForVisualLabels(
      knowledge,
      manifest.labelToVisualLabel.values,
    ),
    store: _PhotoStore(readPhoto),
    decoder: const FlutterImageDecoder(),
    engine: LiteRtInferenceEngine(manifest: manifest, loadModel: load),
  );
  return LeafPhotoCheck(
    analyzer: analyzer,
    preprocessingHash: analyzer.preprocessingHash,
    photos: (reference) async =>
        leafPhotoArtifact(reference, await readPhoto(reference)),
  );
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

final class _PhotoStore implements ArtifactStore {
  const _PhotoStore(this._read);

  final PhotoBytes _read;

  @override
  Future<Uint8List> read(ArtifactRef ref) => _read(ref.id);
}

/// Drops every diagnostic.
final class NoDiagnostics implements DiagnosticSink {
  const NoDiagnostics();

  @override
  void report(DiagnosticEntry entry) {}
}
