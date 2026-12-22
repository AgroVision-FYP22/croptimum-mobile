import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:crypto/crypto.dart';

import '../disease/pack_database.dart';
import '../disease/pack_manifest.dart';
import '../disease/stored_row.dart';

/// What a pack must hold for a reader to accept it. Not exported.
final class PackSpec {
  const PackSpec({
    required this.packId,
    required this.kind,
    required this.tables,
    this.fullTextTables = const [],
    this.schemaVersion = 1,
  });

  final String packId;

  /// Names the pack in errors, for example `soil map`.
  final String kind;
  final List<String> tables;
  final List<String> fullTextTables;
  final int schemaVersion;
}

/// A pack checked against its manifest and opened read-only. Not exported.
final class VerifiedPack {
  VerifiedPack._(this.database, this.info, this.values);

  final PackDatabase database;
  final PackInfo info;

  /// Every `pack_info` row.
  final Map<String, String> values;

  /// Verifies the pack at [packPath] against [manifestPath] and opens it.
  ///
  /// Throws `PortException`: `unavailable` if a file can't be read, `corrupt`
  /// if the manifest or the pack is wrong. It reads the whole pack to hash it.
  static Future<VerifiedPack> open(
    String packPath,
    String manifestPath,
    PackSpec spec,
  ) async {
    final manifest = await _verify(packPath, manifestPath, spec);
    final database = PackDatabase.open(packPath);
    try {
      final values = _inspect(database, manifest, spec);
      return VerifiedPack._(
        database,
        PackInfo(
          packId: spec.packId,
          packVersion: manifest.packVersion,
          kbVersion: manifest.kbVersion,
          reviewStatus: manifest.reviewStatus,
        ),
        values,
      );
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  static Future<PackManifest> _verify(
    String packPath,
    String manifestPath,
    PackSpec spec,
  ) async {
    try {
      final PackManifest manifest;
      try {
        final bytes = await File(manifestPath).readAsBytes();
        manifest = PackManifest.fromJsonFor(
          jsonDecode(utf8.decode(bytes)),
          packId: spec.packId,
          schemaVersion: spec.schemaVersion,
          kind: spec.kind,
        );
      } on FormatException {
        throw corrupt('the manifest is not UTF-8 JSON');
      } on DecodeException catch (e) {
        throw corrupt('manifest ${e.path}: ${e.message}');
      }

      final pack = File(packPath);
      final name = pack.uri.pathSegments.last;
      final entries = manifest.files.where((file) => file.path == name);
      if (entries.length != 1) {
        throw corrupt('the manifest does not describe the pack file once');
      }
      if (await pack.length() != entries.single.bytes) {
        throw corrupt('the pack size differs from the manifest');
      }
      final digest = await sha256.bind(pack.openRead()).first;
      if (digest.toString() != entries.single.sha256) {
        throw corrupt('the pack hash differs from the manifest');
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

  static Map<String, String> _inspect(
    PackDatabase database,
    PackManifest manifest,
    PackSpec spec,
  ) {
    final version = database.select(
      'PRAGMA user_version',
      const [],
      (row) => row.values.single,
    );
    if (version.single != spec.schemaVersion) {
      throw corrupt('unsupported schema version');
    }

    final definitions = Map.fromEntries(
      database.select(
        "SELECT name, sql FROM sqlite_master WHERE type = 'table'",
        const [],
        (row) => MapEntry(row.body('name'), row.body('sql')),
      ),
    );
    for (final table in spec.tables) {
      if (!definitions.containsKey(table)) {
        throw corrupt('the $table table is missing');
      }
    }
    for (final table in spec.fullTextTables) {
      final definition = definitions[table];
      if (definition == null) throw corrupt('the $table table is missing');
      if (!definition.toLowerCase().contains('using fts5')) {
        throw corrupt('$table is not a full-text index');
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
      'packId': spec.packId,
      'schemaVersion': '${spec.schemaVersion}',
      'packVersion': manifest.packVersion,
      'kbVersion': manifest.kbVersion,
      'reviewStatus': manifest.reviewStatus.wireName,
    };
    for (final MapEntry(:key, :value) in expected.entries) {
      if (values[key] != value) {
        throw corrupt('pack_info $key differs from the manifest');
      }
    }
    return Map.unmodifiable(values);
  }
}

/// A `PortException(corrupt)`.
PortException corrupt(String message) =>
    PortException(PortErrorCode.corrupt, message);

/// Reads optional stored values, as [StoredRow] reads required ones.
extension OptionalStoredRow on Map<String, Object?> {
  /// Text, or null when the column is NULL.
  String? optionalText(String column) =>
      this[column] == null ? null : text(column);

  /// An integer, or null when the column is NULL.
  int? optionalInt(String column) {
    final value = this[column];
    if (value == null) return null;
    if (value is! int) throw corrupt('the stored $column is invalid');
    return value;
  }

  /// A required integer.
  int integer(String column) =>
      optionalInt(column) ?? (throw corrupt('the stored $column is missing'));
}
