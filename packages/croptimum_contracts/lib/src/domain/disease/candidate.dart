import '../../json/field_rules.dart';
import '../../json/json_reader.dart';

/// One subject a leaf photo might show.
final class Candidate {
  /// Creates a candidate with a [score] from 0 to 1.
  Candidate({
    required this.subjectId,
    required this.visualLabel,
    required this.score,
    this.calibrationId,
  }) {
    checkString(subjectId, 'subjectId');
    checkString(visualLabel, 'visualLabel');
    checkUnitInterval(score, 'score');
    if (calibrationId case final value?) checkString(value, 'calibrationId');
  }

  /// Decodes a candidate found at [path].
  static Candidate fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = Candidate(
      subjectId: r.requireString('subjectId'),
      visualLabel: r.requireString('visualLabel'),
      score: r.requireDouble('score', min: 0, max: 1),
      calibrationId: r.optionalString('calibrationId'),
    );
    r.done();
    return value;
  }

  /// The disease, pest or healthy class in the knowledge pack.
  final String subjectId;

  /// The classifier label that was scored.
  final String visualLabel;

  /// A ranking value, not a probability unless [calibrationId] is present.
  final double score;

  /// The calibration measured for [score], if any.
  final String? calibrationId;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'subjectId': subjectId,
    'visualLabel': visualLabel,
    'score': score,
    'calibrationId': ?calibrationId,
  };
}
