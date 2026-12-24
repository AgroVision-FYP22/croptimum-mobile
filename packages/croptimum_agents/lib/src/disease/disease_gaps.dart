/// Stable codes for what a disease result leaves missing.
///
/// Namespaced by agent so a result can be checked against the gap pattern in
/// `croptimum_contracts`. Synthesis and the Judge match on these strings.
abstract final class DiseaseGaps {
  /// The topic matches no known disease, or only a healthy class.
  static const String unknownTopic = 'disease.unknown_topic';

  /// The topic could mean several diseases.
  static const String ambiguousTopic = 'disease.ambiguous_topic';

  /// The disease is known but the pack has no passage for the request.
  static const String noGuidance = 'disease.no_guidance';

  /// The cited text comes from a pack no expert has checked.
  static const String unreviewedSource = 'disease.unreviewed_source';

  /// The crop is outside the classifier's coverage. Used by `disease.identify`.
  static const String unsupportedCrop = 'disease.unsupported_crop';

  /// A usable photo is needed. Used by `disease.identify`.
  static const String photoNeeded = 'disease.photo_needed';

  /// The classifier is not confident enough. Used by `disease.identify`.
  static const String lowConfidence = 'disease.low_confidence';

  /// The top class is a pest, not a disease, whether or not the answer was
  /// accepted. Used by `disease.identify`.
  static const String pestSuspected = 'disease.pest_suspected';

  /// An accepted disease has no guidance in the pack. Used by
  /// `disease.identify`.
  static const String guidanceMissing = 'disease.guidance_missing';

  /// The photo was usable but of poor quality (blurred, dark or bright), which
  /// lowers the answer's reliability. Used by `disease.identify`, next to
  /// `disease.low_confidence`.
  static const String photoQualityLow = 'disease.photo_quality_low';

  /// The scores are rankings, not calibrated probabilities. Used by
  /// `disease.identify` while its gate configuration is uncalibrated.
  static const String uncalibratedScores = 'disease.uncalibrated_scores';

  /// The offline guide does not cover the crop.
  static const String cropNotCovered = 'disease.crop_not_covered';

  /// A treatment was asked for, and the book has no product for the disease.
  static const String noTreatment = 'disease.no_treatment';

  /// A treatment was asked for, and it is not certain which disease it is.
  static const String treatmentNeedsDisease = 'disease.treatment_needs_disease';

  /// The model needed for a photo is not installed.
  static const String photoCheckMissing = 'disease.photo_check_missing';
}
