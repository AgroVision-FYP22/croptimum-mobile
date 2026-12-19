import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../support/identify_builders.dart';

/// A programmable [LeafImageAnalyzer]. It records what it was asked and can
/// fail, move a clock or cancel from inside a call.
final class FakeLeafImageAnalyzer implements LeafImageAnalyzer {
  FakeLeafImageAnalyzer({
    VisionCoverage? coverage,
    ImageAssessment? assessment,
    List<LabelScore>? scores,
  }) : coverageValue = coverage ?? makeCoverage(),
       assessment = assessment ?? ImageAssessment(quality: ImageQuality.ok),
       scores = scores ?? labelScores([(earlyBlightLabel, 0.9)]);

  VisionCoverage coverageValue;
  ImageAssessment assessment;
  List<LabelScore> scores;

  /// Thrown by the matching call when set.
  Object? coverageError;
  Object? assessError;
  Object? classifyError;

  /// Run at the start of the matching call, to move a clock or cancel.
  void Function()? onCoverage;
  void Function()? onAssess;
  void Function()? onClassify;

  /// Names of the calls made, in order.
  final List<String> calls = [];

  /// What the last `assess` and `classify` were given.
  ArtifactRef? assessedPhoto;
  ArtifactRef? classifiedPhoto;
  Crop? classifiedCrop;
  Duration? assessTimeout;
  Duration? classifyTimeout;

  @override
  Future<VisionCoverage> coverage() async {
    calls.add('coverage');
    onCoverage?.call();
    if (coverageError case final error?) throw error;
    return coverageValue;
  }

  @override
  Future<ImageAssessment> assess(
    ArtifactRef photo, {
    required Duration timeout,
  }) async {
    calls.add('assess');
    assessedPhoto = photo;
    assessTimeout = timeout;
    onAssess?.call();
    if (assessError case final error?) throw error;
    return assessment;
  }

  @override
  Future<List<LabelScore>> classify(
    ArtifactRef photo,
    Crop crop, {
    required Duration timeout,
  }) async {
    calls.add('classify');
    classifiedPhoto = photo;
    classifiedCrop = crop;
    classifyTimeout = timeout;
    onClassify?.call();
    if (classifyError case final error?) throw error;
    return scores;
  }
}
