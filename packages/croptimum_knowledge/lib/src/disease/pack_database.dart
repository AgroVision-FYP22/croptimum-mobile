import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:sqlite3/sqlite3.dart';

/// A pack's SQLite file, open read-only. Not exported.
final class PackDatabase {
  PackDatabase._(this._database);

  final Database _database;
  bool _closed = false;

  /// Opens the file at [path].
  static PackDatabase open(String path) {
    try {
      return PackDatabase._(sqlite3.open(path, mode: OpenMode.readOnly));
    } on SqliteException catch (e) {
      throw _failure(e);
    } on ArgumentError {
      // How a native library that cannot be loaded shows itself.
      throw PortException(
        PortErrorCode.unavailable,
        'the SQLite library cannot be loaded',
      );
    }
  }

  /// Throws `PortException(unavailable)` if the database has been closed.
  void ensureOpen() {
    if (_closed) {
      throw PortException(PortErrorCode.unavailable, 'the pack is closed');
    }
  }

  /// Runs a read query with [parameters] bound, and maps each row with [map].
  ///
  /// Query failures become `PortException`. What [map] throws passes through.
  List<T> select<T>(
    String sql,
    List<Object?> parameters,
    T Function(Map<String, Object?> row) map,
  ) {
    ensureOpen();
    final ResultSet rows;
    try {
      rows = _database.select(sql, parameters);
    } on SqliteException catch (e) {
      throw _failure(e);
    } on FormatException {
      throw PortException(PortErrorCode.corrupt, 'stored text is not UTF-8');
    }
    return [for (final row in rows) map(row)];
  }

  /// Releases the database.
  void close() {
    if (_closed) return;
    _closed = true;
    _database.close();
  }

  // Not e.toString(): it includes the bound values, which hold user text.
  // 11 is SQLITE_CORRUPT and 26 is SQLITE_NOTADB.
  static PortException _failure(SqliteException e) => PortException(
    e.resultCode == 11 || e.resultCode == 26
        ? PortErrorCode.corrupt
        : PortErrorCode.unavailable,
    e.message,
  );
}
