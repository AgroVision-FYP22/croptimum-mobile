import '../domain/crop.dart';
import '../json/field_rules.dart';
import '../tasks/artifact_ref.dart';

/// Image checks and classification for leaf photos. Implemented in
/// croptimum_local_ai.
///
/// Every method throws `PortException` for a failure of the analyzer itself.
abstract interface class LeafImageAnalyzer {
  /// Model identity and the labels it can score for each crop.
  Future<VisionCoverage> coverage();

  /// Size, decode and quality checks. Never throws for a bad image; reports it.
  Future<ImageAssessment> assess(
    ArtifactRef photo, {
    required Duration timeout,
  });

  /// Scores for [crop]'s labels only, renormalised to sum to 1, highest first.
  /// Throws `PortException(invalidArgument)` if [crop] isn't covered.
  Future<List<LabelScore>> classify(
    ArtifactRef photo,
    Crop crop, {
    required Duration timeout,
  });
}

/// Which model is loaded and what it can recognise.
final class VisionCoverage {
  /// Creates a description of one model. A crop's labels must be present and
  /// distinct.
  VisionCoverage({
    required this.modelId,
    required this.modelVersion,
    required Map<Crop, List<String>> labelsByCrop,
  }) : labelsByCrop = Map.unmodifiable({
         for (final MapEntry(:key, :value) in labelsByCrop.entries)
           key: List<String>.unmodifiable(value),
       }) {
    checkString(modelId, 'modelId');
    checkString(modelVersion, 'modelVersion');
    for (final labels in this.labelsByCrop.values) {
      if (labels.isEmpty) {
        throw ArgumentError('labelsByCrop lists must not be empty');
      }
      if (hasRepeats(labels)) {
        throw ArgumentError('labelsByCrop lists must not repeat a label');
      }
      for (final label in labels) {
        checkString(label, 'labelsByCrop entry');
      }
    }
  }

  /// Identifies the model.
  final String modelId;

  /// Version of the model.
  final String modelVersion;

  /// Visual labels the model can score; an uncovered crop is absent.
  final Map<Crop, List<String>> labelsByCrop;
}

/// Whether a photo is good enough to classify.
enum ImageQuality {
  /// Good enough to rely on.
  ok('ok'),

  /// Usable, but too poor to accept an answer from.
  degraded('degraded'),

  /// Not usable.
  rejected('rejected');

  const ImageQuality(this.wireName);

  /// Stable name for logs.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ImageQuality fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// A problem found with a photo.
enum ImageIssue {
  /// The bytes can't be read as the image they claim to be.
  corrupt('corrupt'),

  /// Too many bytes or pixels.
  tooLarge('too_large'),

  /// Too few pixels.
  tooSmall('too_small'),

  /// Not an accepted media type.
  unsupportedType('unsupported_type'),

  /// Out of focus or moved.
  blurred('blurred'),

  /// Under-exposed.
  tooDark('too_dark'),

  /// Over-exposed.
  tooBright('too_bright');

  const ImageIssue(this.wireName);

  /// Stable name for logs.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ImageIssue fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// The outcome of checking one photo.
final class ImageAssessment {
  /// [reasons] must be empty for `ok`, and otherwise not empty nor repeated.
  ImageAssessment({required this.quality, List<ImageIssue> reasons = const []})
    : reasons = List.unmodifiable(reasons) {
    if ((quality == ImageQuality.ok) != this.reasons.isEmpty) {
      throw ArgumentError('reasons must be empty exactly when quality is ok');
    }
    if (hasRepeats(this.reasons)) {
      throw ArgumentError('reasons must not repeat');
    }
  }

  /// Overall verdict.
  final ImageQuality quality;

  /// Why the photo is not `ok`.
  final List<ImageIssue> reasons;
}

/// How strongly the classifier favours one label.
final class LabelScore {
  /// Creates a score from 0 to 1.
  LabelScore({required this.visualLabel, required this.score}) {
    checkString(visualLabel, 'visualLabel');
    checkUnitInterval(score, 'score');
  }

  /// The classifier label.
  final String visualLabel;

  /// A ranking value, not a probability until calibration is measured.
  final double score;
}
