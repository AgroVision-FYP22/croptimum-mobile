import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// Whether an implementation can run now.
final class Availability {
  /// Records an observation of readiness.
  Availability({
    required this.implId,
    required this.generation,
    required this.ready,
    this.reason,
    required this.observedAt,
  }) {
    checkString(implId, 'implId');
    checkAtLeast(generation, 0, 'generation');
    if (reason case final value?) checkString(value, 'reason');
    checkTimestamp(observedAt, 'observedAt');
  }

  /// Decodes availability found at [path].
  static Availability fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = Availability(
      implId: r.requireString('implId'),
      generation: r.requireInt('generation', min: 0),
      ready: r.requireBool('ready'),
      reason: r.optionalString('reason'),
      observedAt: r.requireTimestamp('observedAt'),
    );
    r.done();
    return value;
  }

  /// Implementation observed.
  final String implId;

  /// Rises with each change, so a stale read can be detected.
  final int generation;

  /// Whether it can take a task.
  final bool ready;

  /// Why it is not ready.
  final String? reason;

  /// When this was seen, in UTC.
  final DateTime observedAt;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'implId': implId,
    'generation': generation,
    'ready': ready,
    'reason': ?reason,
    'observedAt': JsonWrite.toUtcIso(observedAt),
  };
}
