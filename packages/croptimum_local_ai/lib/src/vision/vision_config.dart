/// Quality thresholds. They are placeholders: nothing has been measured on
/// field photos, and [calibrated] stays false until it has.
final class VisionConfig {
  /// Creates thresholds; each reject value is at least as extreme as its
  /// degraded value.
  VisionConfig({
    this.blurRejectBelow = 20,
    this.blurDegradedBelow = 60,
    this.darkRejectBelow = 30,
    this.darkDegradedBelow = 50,
    this.brightRejectAbove = 230,
    this.brightDegradedAbove = 210,
  }) {
    if (blurRejectBelow > blurDegradedBelow ||
        darkRejectBelow > darkDegradedBelow ||
        brightRejectAbove < brightDegradedAbove) {
      throw ArgumentError('a reject threshold is inside its degraded one');
    }
  }

  /// Variance of the Laplacian under which a photo is rejected as blurred.
  final double blurRejectBelow;

  /// Variance of the Laplacian under which a photo is degraded.
  final double blurDegradedBelow;

  /// Mean luminance (0 to 255) under which a photo is rejected as too dark.
  final double darkRejectBelow;

  /// Mean luminance under which a photo is degraded as dark.
  final double darkDegradedBelow;

  /// Mean luminance over which a photo is rejected as too bright.
  final double brightRejectAbove;

  /// Mean luminance over which a photo is degraded as bright.
  final double brightDegradedAbove;

  /// Always false for these placeholders.
  bool get calibrated => false;
}
