/// A value of a type that has no registered codec cannot be stored.
class UnregisteredValueTypeException implements Exception {
  UnregisteredValueTypeException(this.type);

  final String type;

  @override
  String toString() =>
      'UnregisteredValueTypeException: no codec for value type "$type". '
      'Register one before storing results of this type.';
}

/// The journal could not be written or read. The store stops accepting changes
/// until [DurableWorkflowStateStore.recover] rebuilds it from what is stored.
class WorkflowJournalException implements Exception {
  WorkflowJournalException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'WorkflowJournalException: $message';
}

/// Replaying the journal did not reproduce what was recorded, so the stored
/// history cannot be trusted. Nothing is guessed.
class WorkflowRecoveryException implements Exception {
  WorkflowRecoveryException(this.seq, this.message);

  /// The journal entry that failed.
  final int seq;
  final String message;

  @override
  String toString() => 'WorkflowRecoveryException at entry $seq: $message';
}
