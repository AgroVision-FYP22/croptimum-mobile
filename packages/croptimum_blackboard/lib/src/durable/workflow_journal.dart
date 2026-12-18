/// One command the store accepted, as it was written to the journal.
class JournalEntry {
  const JournalEntry({
    required this.seq,
    required this.kind,
    required this.turnId,
    required this.revision,
    required this.request,
    required this.responseDigest,
    required this.at,
  });

  /// Position in the journal, from 1, without gaps among surviving entries.
  final int seq;

  /// Which store command this is, such as `start` or `commit`.
  final String kind;
  final String turnId;
  final int revision;

  /// The encoded request, as JSON text.
  final String request;

  /// SHA-256 of what the command returned, to check a replay.
  final String responseDigest;

  /// When it was written.
  final DateTime at;
}

/// Where accepted commands are kept so that a restart can rebuild the store.
///
/// An append is all or nothing. If it throws, the entry is not stored.
abstract interface class WorkflowJournal {
  /// Stores an entry and returns its [JournalEntry.seq].
  Future<int> append({
    required String kind,
    required String turnId,
    required int revision,
    required String request,
    required String responseDigest,
    required DateTime at,
  });

  /// Every stored entry, oldest first.
  Future<List<JournalEntry>> readAll();

  /// Deletes every entry of turns that ended before [endedBefore]: a turn
  /// counts as ended when its last entry is a completion or cancellation.
  /// Returns how many entries were removed.
  Future<int> purgeEndedBefore(DateTime endedBefore);

  Future<void> close();
}

/// Command kinds that end a turn.
const endingKinds = {'complete', 'cancel'};
