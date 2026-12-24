import 'dart:typed_data';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_gate_config.dart';

/// Turns the turn's photo reference into the [ArtifactRef] the classifier
/// reads. The app supplies it, because only the app knows where photos are.
///
/// Throws [PortException]: `unavailable` when the photo cannot be read, and
/// `invalidArgument` or `corrupt` when it is not a photo the check accepts.
typedef LeafPhotoResolver = Future<ArtifactRef> Function(String reference);

/// What identifying a disease from a photo needs besides the knowledge pack.
final class LeafPhotoCheck {
  const LeafPhotoCheck({
    required this.analyzer,
    required this.photos,
    required this.preprocessingHash,
    this.gateConfig,
  });

  final LeafImageAnalyzer analyzer;
  final LeafPhotoResolver photos;

  /// Identifies the model's preprocessing in the evidence record.
  final String preprocessingHash;

  /// Defaults to the uncalibrated placeholder.
  final DiseaseGateConfig? gateConfig;
}

/// Everything the Disease agent runs on.
///
/// The pack is always needed: it also says which disease a classifier label
/// means. Without [photoCheck], which needs the model, named diseases can still
/// be looked up and a photo is answered with "not available".
final class DiseaseServices {
  const DiseaseServices({
    required this.knowledge,
    required this.diagnostics,
    this.photoCheck,
  });

  final DiseaseKnowledge knowledge;
  final DiagnosticSink diagnostics;
  final LeafPhotoCheck? photoCheck;
}

/// The reference for a leaf photo with these [bytes], whose type is read from
/// the bytes and not from the file name.
///
/// Throws [PortException] (`invalidArgument`) for anything but a JPEG, PNG or
/// WebP image.
ArtifactRef leafPhotoArtifact(String reference, Uint8List bytes) {
  bool has(int at, List<int> expected) {
    if (bytes.length < at + expected.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (bytes[at + i] != expected[i]) return false;
    }
    return true;
  }

  final mime = has(0, const [0xFF, 0xD8, 0xFF])
      ? 'image/jpeg'
      : has(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      ? 'image/png'
      : has(0, 'RIFF'.codeUnits) && has(8, 'WEBP'.codeUnits)
      ? 'image/webp'
      : throw PortException(
          PortErrorCode.invalidArgument,
          'not a JPEG, PNG or WebP image',
        );
  return ArtifactRef(
    id: reference,
    sha256: bytesDigest(bytes),
    mime: mime,
    bytes: bytes.length,
  );
}
