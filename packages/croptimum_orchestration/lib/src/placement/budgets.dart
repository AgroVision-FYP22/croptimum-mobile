/// What is left to spend in this turn. M14 computes the allowances.
///
/// `null` means no limit is set, not that the value is unknown.
final class Budgets {
  /// Creates validated budgets.
  Budgets({
    this.energyMj,
    this.dataBytes,
    this.deadlineMs,
    this.elapsedMs = 0,
  }) {
    for (final (value, name) in [
      (energyMj, 'energyMj'),
      (dataBytes, 'dataBytes'),
      (deadlineMs, 'deadlineMs'),
      (elapsedMs, 'elapsedMs'),
    ]) {
      if (value != null && value < 0) {
        throw ArgumentError('$name must not be negative');
      }
    }
  }

  /// Energy still allowed, in millijoules.
  final int? energyMj;

  /// Metered bytes still allowed.
  final int? dataBytes;

  /// The turn's deadline, in milliseconds from its start.
  final int? deadlineMs;

  /// Time already spent in the turn, in milliseconds.
  final int elapsedMs;

  /// Time left before the deadline; null if there is no deadline.
  int? get remainingDeadlineMs {
    final deadline = deadlineMs;
    return deadline == null ? null : deadline - elapsedMs;
  }

  /// JSON form for the decision log; unset limits are omitted.
  Map<String, Object?> toJson() => {
    'energyMj': ?energyMj,
    'dataBytes': ?dataBytes,
    'deadlineMs': ?deadlineMs,
    'elapsedMs': elapsedMs,
  };
}
