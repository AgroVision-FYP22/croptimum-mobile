import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The thresholds that turn classifier scores into a [DiseaseGate].
///
/// Scores from the public model are rankings, not probabilities (decision
/// D16), so the values here are placeholders until calibration is measured.
/// [calibrated] says whether they have been.
final class DiseaseGateConfig {
  /// Creates a config. Every value is from 0 to 1 and [rejectBelow] must not
  /// exceed [acceptMin].
  DiseaseGateConfig({
    required this.acceptMin,
    required this.marginMin,
    required this.rejectBelow,
    required this.calibrated,
  }) {
    final violation = _violation(acceptMin, marginMin, rejectBelow);
    if (violation != null) throw ArgumentError(violation);
  }

  /// Decodes a config found at [path]. Throws [DecodeException].
  static DiseaseGateConfig fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final acceptMin = r.requireDouble('acceptMin', min: 0, max: 1);
    final marginMin = r.requireDouble('marginMin', min: 0, max: 1);
    final rejectBelow = r.requireDouble('rejectBelow', min: 0, max: 1);
    final calibrated = r.requireBool('calibrated');
    r.done();
    if (_violation(acceptMin, marginMin, rejectBelow) != null) {
      throw DecodeException(
        r.pathOf('rejectBelow'),
        'must not exceed acceptMin',
      );
    }
    return DiseaseGateConfig(
      acceptMin: acceptMin,
      marginMin: marginMin,
      rejectBelow: rejectBelow,
      calibrated: calibrated,
    );
  }

  /// The phase 1 values: a guess that keeps the answer cautious, flagged as not
  /// calibrated.
  static final DiseaseGateConfig placeholder = DiseaseGateConfig(
    acceptMin: 0.70,
    marginMin: 0.20,
    rejectBelow: 0.40,
    calibrated: false,
  );

  static String? _violation(
    double acceptMin,
    double marginMin,
    double rejectBelow,
  ) {
    for (final (name, value) in [
      ('acceptMin', acceptMin),
      ('marginMin', marginMin),
      ('rejectBelow', rejectBelow),
    ]) {
      if (!value.isFinite || value < 0 || value > 1) {
        return '$name must be from 0 to 1';
      }
    }
    if (rejectBelow > acceptMin) return 'rejectBelow must not exceed acceptMin';
    return null;
  }

  /// The top score from which an answer may be accepted.
  final double acceptMin;

  /// The least lead the top score needs over the second to be accepted.
  final double marginMin;

  /// Below this top score the photo is out of scope.
  final double rejectBelow;

  /// Whether the thresholds were set from measured calibration.
  final bool calibrated;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'acceptMin': acceptMin,
    'marginMin': marginMin,
    'rejectBelow': rejectBelow,
    'calibrated': calibrated,
  };
}
