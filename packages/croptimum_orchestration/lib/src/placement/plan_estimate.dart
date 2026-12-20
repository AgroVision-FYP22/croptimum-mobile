/// What a whole plan is expected to cost. M12 and M13 compute it.
final class PlanEstimate {
  /// Creates a validated estimate; every value may be unknown.
  PlanEstimate({this.makespanMs, this.energyMj, this.bytes, this.objective}) {
    for (final (value, name) in [
      (makespanMs, 'makespanMs'),
      (energyMj, 'energyMj'),
      (bytes, 'bytes'),
    ]) {
      if (value != null && value < 0) {
        throw ArgumentError('$name must not be negative');
      }
    }
    if (objective case final value? when !value.isFinite) {
      throw ArgumentError('objective must be finite');
    }
  }

  /// Completion time of the whole plan, in milliseconds.
  final int? makespanMs;

  /// Device energy, in millijoules.
  final int? energyMj;

  /// Metered bytes.
  final int? bytes;

  /// Value of the search objective.
  final double? objective;

  /// JSON form for the decision log; unknown values are omitted.
  Map<String, Object?> toJson() => {
    'makespanMs': ?makespanMs,
    'energyMj': ?energyMj,
    'bytes': ?bytes,
    'objective': ?objective,
  };
}
