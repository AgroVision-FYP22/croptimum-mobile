import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:test/test.dart';

import '../support/test_pack.dart';

void main() {
  late TestPack files;

  tearDown(() => files.delete());

  Future<DiseasePack> openAndClose() async {
    final pack = await files.open();
    addTearDown(pack.close);
    return pack;
  }

  group('a good pack', () {
    setUp(() => files = TestPack.build());

    test('opens and reports its identity', () async {
      final pack = await openAndClose();

      expect(pack.info.packId, 'croptimum.disease');
      expect(pack.info.packVersion, '0.0.1');
      expect(pack.info.kbVersion, 'test');
      expect(pack.info.reviewStatus, ReviewStatus.unreviewed);
    });

    test('cannot be read once closed, and can be closed twice', () async {
      final pack = await files.open();
      pack
        ..close()
        ..close();

      expect(() => pack.info, throwsPort(PortErrorCode.unavailable));
    });

    test('is unavailable without the pack file', () {
      File(files.packPath).deleteSync();

      expect(files.open(), throwsPort(PortErrorCode.unavailable));
    });

    test('is unavailable without the manifest', () {
      File(files.manifestPath).deleteSync();

      expect(files.open(), throwsPort(PortErrorCode.unavailable));
    });

    final manifestEdits = <String, void Function(Map<String, Object?>)>{
      'a wrong hash': (m) => _file(m)['sha256'] = '0' * 64,
      'a wrong size': (m) => _file(m)['bytes'] = 1,
      'no entry for the pack file': (m) => _file(m)['path'] = 'other.sqlite',
      'another schema version': (m) => m['schemaVersion'] = 1,
      'another pack ID': (m) => m['packId'] = 'croptimum.other',
      'another pack version than the pack': (m) => m['packVersion'] = '0.0.2',
      'another knowledge version than the pack': (m) => m['kbVersion'] = 'new',
      'another review status than the pack': (m) =>
          m['reviewStatus'] = 'reviewed',
    };
    for (final MapEntry(key: name, value: edit) in manifestEdits.entries) {
      test('is corrupt when the manifest has $name', () {
        files.writeManifest(edit);

        expect(files.open(), throwsPort(PortErrorCode.corrupt));
      });
    }

    final manifestBytes = <String, List<int>>{
      'not JSON': 'not json'.codeUnits,
      'not UTF-8': [0xff, 0xfe, 0x00],
    };
    for (final MapEntry(key: name, value: bytes) in manifestBytes.entries) {
      test('is corrupt when the manifest is $name', () {
        File(files.manifestPath).writeAsBytesSync(bytes);

        expect(files.open(), throwsPort(PortErrorCode.corrupt));
      });
    }

    test('is corrupt when the file is not a database', () {
      File(files.packPath).writeAsStringSync('not a database ' * 100);
      files.writeManifest();

      expect(files.open(), throwsPort(PortErrorCode.corrupt));
    });
  });

  final brokenPacks = <String, String>{
    'another schema version': 'PRAGMA user_version = 1',
    for (final table in [
      'pack_info',
      'source',
      'subject',
      'subject_alias',
      'distinction',
      'passage',
      'passage_fts',
      'alias_fts',
    ])
      'no $table table': 'DROP TABLE $table',
    'a view in place of a table':
        'DROP TABLE distinction; CREATE VIEW distinction AS SELECT 1',
    'a passage index that is not full-text':
        'DROP TABLE passage_fts; CREATE TABLE passage_fts (body TEXT)',
    'an alias index that is not full-text':
        'DROP TABLE alias_fts; CREATE TABLE alias_fts (alias_norm TEXT)',
    for (final key in [
      'packId',
      'schemaVersion',
      'packVersion',
      'kbVersion',
      'reviewStatus',
    ]) ...{
      'no $key in pack_info': "DELETE FROM pack_info WHERE key = '$key'",
      'another $key in pack_info':
          "UPDATE pack_info SET value = 'x' WHERE key = '$key'",
    },
    'a pack_info value that is not text':
        "UPDATE pack_info SET value = X'00' WHERE key = 'packVersion'",
  };
  for (final MapEntry(key: name, value: sql) in brokenPacks.entries) {
    test('is corrupt when the pack has $name', () {
      files = TestPack.build(sql: [sql]);

      expect(files.open(), throwsPort(PortErrorCode.corrupt));
    });
  }
}

Map<String, Object?> _file(Map<String, Object?> manifest) =>
    (manifest['files'] as List).single as Map<String, Object?>;
