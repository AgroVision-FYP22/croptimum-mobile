import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'pack_manifest.dart';

/// A disease pack that has been checked against its manifest and opened
/// read-only.
final class DiseasePack {
  DiseasePack._(this._database, this._info);

  final Database _database;
  final PackInfo _info;
  bool _closed = false;

  /// Verifies the pack at [packPath] against [manifestPath] and opens it.
  ///
  /// Throws `PortException`: `unavailable` if a file can't be read, `corrupt`
  /// if the manifest or the pack is wrong. It reads the whole pack to hash it.
  static Future<DiseasePack> open(String packPath, String manifestPath) async {
    await _verify(packPath, manifestPath);
    final database = _guard(() {
      try {
        return sqlite3.open(packPath, mode: OpenMode.readOnly);
      } on ArgumentError {
        throw PortException(
          PortErrorCode.unavailable,
          'the SQLite library cannot be loaded',
        );
      }
    });
    try {
      return DiseasePack._(database, _guard(() => _inspect(database)));
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  /// Identity of the pack.
  PackInfo get info {
    ensureOpen();
    return _info;
  }

  /// Throws `PortException(unavailable)` if the pack has been closed.
  void ensureOpen() {
    if (_closed) {
      throw PortException(PortErrorCode.unavailable, 'the pack is closed');
    }
  }

  /// Runs a read query with [parameters] bound, and maps each row with [map].
  ///
  /// A row that [map] cannot turn into a value makes the pack `corrupt`.
  List<T> select<T>(
    String sql,
    List<Object?> parameters,
    T Function(Map<String, Object?> row) map,
  ) {
    ensureOpen();
    return _guard(
      () => [for (final row in _database.select(sql, parameters)) map(row)],
    );
  }

  /// Releases the database.
  void close() {
    if (_closed) return;
    _closed = true;
    _database.close();
  }

  static Future<void> _verify(String packPath, String manifestPath) async {
    try {
      final PackManifest manifest;
      try {
        final bytes = await File(manifestPath).readAsBytes();
        manifest = PackManifest.fromJson(jsonDecode(utf8.decode(bytes)));
      } on FormatException {
        throw _corrupt('the manifest is not UTF-8 JSON');
      } on DecodeException catch (e) {
        throw _corrupt('manifest ${e.path}: ${e.message}');
      }

      final pack = File(packPath);
      final name = pack.uri.pathSegments.last;
      final entries = manifest.files.where((file) => file.path == name);
      if (entries.length != 1) {
        throw _corrupt('the manifest does not describe the pack file once');
      }
      if (await pack.length() != entries.single.bytes) {
        throw _corrupt('the pack size differs from the manifest');
      }
      final digest = await sha256.bind(pack.openRead()).first;
      if (digest.toString() != entries.single.sha256) {
        throw _corrupt('the pack hash differs from the manifest');
      }
    } on FileSystemException catch (e) {
      // The path is left out: it can hold the device user's name.
      throw PortException(
        PortErrorCode.unavailable,
        'the pack or its manifest cannot be read: '
        '${e.osError?.message ?? e.message}',
      );
    }
  }

  /// Checks the schema and reads the pack's identity.
  static PackInfo _inspect(Database database) {
    final version = database.select('PRAGMA user_version').single.values.single;
    if (version != PackManifest.schemaVersion) {
      throw _corrupt('unsupported schema version');
    }
    final indexes = database.select(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name IN ('passage_fts', 'alias_fts') AND sql LIKE '%fts5%'",
    );
    if (indexes.length != 2) throw _corrupt('a full-text index is missing');

    final values = {
      for (final row in database.select('SELECT key, value FROM pack_info'))
        row['key'] as String: row['value'] as String,
    };
    if (values['packId'] != PackManifest.packId) {
      throw _corrupt('pack_info names another pack');
    }
    return PackInfo(
      packId: values['packId']!,
      packVersion: values['packVersion']!,
      kbVersion: values['kbVersion']!,
      reviewStatus: ReviewStatus.fromWire(
        values['reviewStatus']!,
        'pack_info.reviewStatus',
      ),
    );
  }

  static PortException _corrupt(String message) =>
      PortException(PortErrorCode.corrupt, message);

  /// Turns library and bad-value failures into [PortException].
  static T _guard<T>(T Function() read) {
    try {
      return read();
    } on SqliteException catch (e) {
      // Not e.toString(): it includes the bound values, which hold user text.
      // 11 is SQLITE_CORRUPT and 26 is SQLITE_NOTADB.
      throw PortException(
        e.resultCode == 11 || e.resultCode == 26
            ? PortErrorCode.corrupt
            : PortErrorCode.unavailable,
        e.message,
      );
    } on DecodeException catch (e) {
      throw _corrupt('${e.path}: ${e.message}');
    } on FormatException {
      throw _corrupt('a stored value cannot be parsed');
    } on ArgumentError catch (e) {
      throw _corrupt('a stored value is invalid: ${e.message}');
    } on TypeError {
      throw _corrupt('a stored value is missing or has the wrong type');
    }
  }
}
