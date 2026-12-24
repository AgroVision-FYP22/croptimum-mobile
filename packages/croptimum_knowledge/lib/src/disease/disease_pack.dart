import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:crypto/crypto.dart';

import 'fts_query.dart';
import 'pack_database.dart';
import 'pack_manifest.dart';
import 'stored_row.dart';
import 'text_normalizer.dart';

// A part, so that the adapter can query the pack and nothing outside can.
part 'sqlite_disease_knowledge.dart';

/// A disease pack that has been checked against its manifest and opened
/// read-only.
final class DiseasePack {
  DiseasePack._(this._database, this._info);

  static const List<String> _tables = [
    'pack_info',
    'source',
    'subject',
    'subject_alias',
    'distinction',
    'treatment',
    'passage',
    'passage_fts',
    'alias_fts',
  ];

  static const List<String> _fullTextTables = ['passage_fts', 'alias_fts'];

  final PackDatabase _database;
  final PackInfo _info;

  /// Verifies the pack at [packPath] against [manifestPath] and opens it.
  ///
  /// Throws `PortException`: `unavailable` if a file can't be read, `corrupt`
  /// if the manifest or the pack is wrong. It reads the whole pack to hash it.
  static Future<DiseasePack> open(String packPath, String manifestPath) async {
    final manifest = await _verify(packPath, manifestPath);
    final database = PackDatabase.open(packPath);
    try {
      return DiseasePack._(database, _inspect(database, manifest));
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  /// Identity of the pack.
  PackInfo get info {
    _database.ensureOpen();
    return _info;
  }

  /// Releases the database.
  void close() => _database.close();

  static Future<PackManifest> _verify(
    String packPath,
    String manifestPath,
  ) async {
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
      return manifest;
    } on FileSystemException catch (e) {
      // The path is left out: it can hold the device user's name.
      throw PortException(
        PortErrorCode.unavailable,
        'the pack or its manifest cannot be read: '
        '${e.osError?.message ?? e.message}',
      );
    }
  }

  /// Checks the schema, and that the pack says what its manifest says.
  static PackInfo _inspect(PackDatabase database, PackManifest manifest) {
    final version = database.select(
      'PRAGMA user_version',
      const [],
      (row) => row.values.single,
    );
    if (version.single != PackManifest.schemaVersion) {
      throw _corrupt('unsupported schema version');
    }

    final definitions = Map.fromEntries(
      database.select(
        "SELECT name, sql FROM sqlite_master WHERE type = 'table'",
        const [],
        (row) => MapEntry(row.body('name'), row.body('sql')),
      ),
    );
    for (final table in _tables) {
      if (!definitions.containsKey(table)) {
        throw _corrupt('the $table table is missing');
      }
    }
    for (final table in _fullTextTables) {
      if (!definitions[table]!.toLowerCase().contains('using fts5')) {
        throw _corrupt('$table is not a full-text index');
      }
    }

    final values = Map.fromEntries(
      database.select(
        'SELECT key, value FROM pack_info',
        const [],
        (row) => MapEntry(row.text('key'), row.text('value')),
      ),
    );
    final expected = {
      'packId': PackManifest.packId,
      'schemaVersion': '${PackManifest.schemaVersion}',
      'packVersion': manifest.packVersion,
      'kbVersion': manifest.kbVersion,
      'reviewStatus': manifest.reviewStatus.wireName,
    };
    for (final MapEntry(:key, :value) in expected.entries) {
      if (values[key] != value) {
        throw _corrupt('pack_info $key differs from the manifest');
      }
    }
    return PackInfo(
      packId: PackManifest.packId,
      packVersion: manifest.packVersion,
      kbVersion: manifest.kbVersion,
      reviewStatus: manifest.reviewStatus,
    );
  }

  static PortException _corrupt(String message) =>
      PortException(PortErrorCode.corrupt, message);
}
