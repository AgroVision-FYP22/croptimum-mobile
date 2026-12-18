import 'package:sqlite3/sqlite3.dart';

import 'errors.dart';
import 'workflow_journal.dart';

/// The newest schema this code understands.
const journalSchemaVersion = 1;

/// A journal in a SQLite file.
///
/// One table, `workflow_command`, written one row per accepted command in a
/// single statement, so an entry is either stored or not. The file uses
/// write-ahead logging and full synchronous writes, so a stored entry survives
/// a crash or power loss.
class SqliteWorkflowJournal implements WorkflowJournal {
  SqliteWorkflowJournal._(this._db);

  /// Opens [path], creating the file and table if needed.
  ///
  /// Throws [WorkflowJournalException] for a file written by a newer version
  /// of the app, which must not be changed by an older one.
  factory SqliteWorkflowJournal.open(String path) =>
      SqliteWorkflowJournal._open(sqlite3.open(path));

  /// A journal in memory that is lost on close. For tests.
  factory SqliteWorkflowJournal.inMemory() =>
      SqliteWorkflowJournal._open(sqlite3.openInMemory());

  static SqliteWorkflowJournal _open(Database db) {
    try {
      final version = db.select('PRAGMA user_version').first.values.first;
      if (version is int && version > journalSchemaVersion) {
        throw WorkflowJournalException(
          'The journal is version $version, newer than this app supports '
          '($journalSchemaVersion).',
        );
      }
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = FULL');
      db.execute('''
        CREATE TABLE IF NOT EXISTS workflow_command (
          seq INTEGER PRIMARY KEY AUTOINCREMENT,
          kind TEXT NOT NULL,
          turn_id TEXT NOT NULL,
          revision INTEGER NOT NULL,
          request TEXT NOT NULL,
          response_digest TEXT NOT NULL,
          at_us INTEGER NOT NULL
        )
      ''');
      db.execute(
        'CREATE INDEX IF NOT EXISTS workflow_command_turn '
        'ON workflow_command (turn_id)',
      );
      db.execute('PRAGMA user_version = $journalSchemaVersion');
      return SqliteWorkflowJournal._(db);
    } on Object {
      db.close();
      rethrow;
    }
  }

  final Database _db;

  @override
  Future<int> append({
    required String kind,
    required String turnId,
    required int revision,
    required String request,
    required String responseDigest,
    required DateTime at,
  }) async {
    try {
      _db.execute(
        'INSERT INTO workflow_command '
        '(kind, turn_id, revision, request, response_digest, at_us) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          kind,
          turnId,
          revision,
          request,
          responseDigest,
          at.microsecondsSinceEpoch,
        ],
      );
      return _db.lastInsertRowId;
    } on SqliteException catch (error) {
      throw WorkflowJournalException(
        'The journal could not be written: ${error.message}',
        cause: error,
      );
    }
  }

  @override
  Future<List<JournalEntry>> readAll() async {
    try {
      final rows = _db.select(
        'SELECT seq, kind, turn_id, revision, request, response_digest, at_us '
        'FROM workflow_command ORDER BY seq',
      );
      return [
        for (final row in rows)
          JournalEntry(
            seq: row['seq'] as int,
            kind: row['kind'] as String,
            turnId: row['turn_id'] as String,
            revision: row['revision'] as int,
            request: row['request'] as String,
            responseDigest: row['response_digest'] as String,
            at: DateTime.fromMicrosecondsSinceEpoch(
              row['at_us'] as int,
              isUtc: true,
            ),
          ),
      ];
    } on SqliteException catch (error) {
      throw WorkflowJournalException(
        'The journal could not be read: ${error.message}',
        cause: error,
      );
    }
  }

  @override
  Future<int> purgeEndedBefore(DateTime endedBefore) async {
    try {
      _db.execute('BEGIN IMMEDIATE');
      _db.execute(
        '''
        DELETE FROM workflow_command WHERE turn_id IN (
          SELECT turn_id FROM workflow_command c
          WHERE seq = (SELECT MAX(seq) FROM workflow_command
                       WHERE turn_id = c.turn_id)
            AND kind IN ('complete', 'cancel')
            AND at_us < ?
        )
        ''',
        [endedBefore.microsecondsSinceEpoch],
      );
      final removed = _db.updatedRows;
      _db.execute('COMMIT');
      return removed;
    } on SqliteException catch (error) {
      try {
        _db.execute('ROLLBACK');
      } on SqliteException {
        // Nothing was open to roll back.
      }
      throw WorkflowJournalException(
        'The journal could not be purged: ${error.message}',
        cause: error,
      );
    }
  }

  @override
  Future<void> close() async => _db.close();
}
