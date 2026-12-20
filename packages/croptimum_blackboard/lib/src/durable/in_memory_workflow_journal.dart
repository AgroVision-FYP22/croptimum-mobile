import 'errors.dart';
import 'workflow_journal.dart';

/// A journal kept in memory, for tests and for builds without storage.
///
/// It loses everything when the process ends. [failNextAppend] makes the next
/// append fail, to test what happens when storage fails.
class InMemoryWorkflowJournal implements WorkflowJournal {
  final List<JournalEntry> _entries = [];
  bool failNextAppend = false;

  @override
  Future<int> append({
    required String kind,
    required String turnId,
    required int revision,
    required String request,
    required String responseDigest,
    required DateTime at,
  }) async {
    if (failNextAppend) {
      failNextAppend = false;
      throw WorkflowJournalException('The journal is full.');
    }
    final seq = _entries.isEmpty ? 1 : _entries.last.seq + 1;
    _entries.add(
      JournalEntry(
        seq: seq,
        kind: kind,
        turnId: turnId,
        revision: revision,
        request: request,
        responseDigest: responseDigest,
        at: at,
      ),
    );
    return seq;
  }

  @override
  Future<List<JournalEntry>> readAll() async => List.unmodifiable(_entries);

  @override
  Future<int> purgeEndedBefore(DateTime endedBefore) async {
    final last = <String, JournalEntry>{};
    for (final entry in _entries) {
      last[entry.turnId] = entry;
    }
    final doomed = {
      for (final entry in last.values)
        if (endingKinds.contains(entry.kind) && entry.at.isBefore(endedBefore))
          entry.turnId,
    };
    final before = _entries.length;
    _entries.removeWhere((entry) => doomed.contains(entry.turnId));
    return before - _entries.length;
  }

  @override
  Future<void> close() async {}
}
