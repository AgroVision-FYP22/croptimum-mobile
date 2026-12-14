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

    test('is opened read-only', () async {
      final pack = await openAndClose();

      expect(
        () => pack.select('DELETE FROM passage', const [], (row) => row),
        throwsPort(PortErrorCode.unavailable),
      );
    });

    test('keeps bound values out of query errors', () async {
      final pack = await openAndClose();

      expect(
        () => pack.select('SELECT ? FROM no_such_table', [
          'what the user typed',
        ], (row) => row),
        throwsA(
          isA<PortException>().having(
            (e) => e.toString(),
            'text',
            isNot(contains('what the user typed')),
          ),
        ),
      );
    });

    test('cannot be read once closed, and can be closed twice', () async {
      final pack = await files.open();
      pack
        ..close()
        ..close();

      expect(() => pack.info, throwsPort(PortErrorCode.unavailable));
      expect(
        () => pack.select('SELECT 1', const [], (row) => row),
        throwsPort(PortErrorCode.unavailable),
      );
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
      'another schema version': (m) => m['schemaVersion'] = 2,
      'another pack ID': (m) => m['packId'] = 'croptimum.other',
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
    'another schema version': 'PRAGMA user_version = 2',
    'no passage index': 'DROP TABLE passage_fts',
    'no alias index': 'DROP TABLE alias_fts',
    'an alias table that is not full-text':
        'DROP TABLE alias_fts; CREATE TABLE alias_fts (alias_norm TEXT)',
    'no pack version': "DELETE FROM pack_info WHERE key = 'packVersion'",
    'an unknown review status':
        "UPDATE pack_info SET value = 'maybe' WHERE key = 'reviewStatus'",
    'another pack ID in pack_info':
        "UPDATE pack_info SET value = 'x' WHERE key = 'packId'",
  };
  for (final MapEntry(key: name, value: sql) in brokenPacks.entries) {
    test('is corrupt when the pack has $name', () {
      files = TestPack.build(sql: [sql]);

      expect(files.open(), throwsPort(PortErrorCode.corrupt));
    });
  }

  test('is unavailable when the pack has no pack_info table', () {
    files = TestPack.build(sql: ['DROP TABLE pack_info']);

    expect(files.open(), throwsPort(PortErrorCode.unavailable));
  });
}

Map<String, Object?> _file(Map<String, Object?> manifest) =>
    (manifest['files'] as List).single as Map<String, Object?>;
