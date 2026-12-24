import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// Matches a `PortException` with [code].
Matcher throwsPort(PortErrorCode code) =>
    throwsA(isA<PortException>().having((e) => e.code, 'code', code));

/// A tiny pack with synthetic text, in a temporary directory.
final class TestPack {
  TestPack._(this.directory);

  final Directory directory;

  String get packPath => '${directory.path}/disease_pack.sqlite';

  String get manifestPath => '${directory.path}/manifest.json';

  /// Builds the pack, runs [sql] over it to change it, and writes a manifest
  /// that matches the result.
  static TestPack build({List<String> sql = const []}) {
    final pack = TestPack._(
      Directory.systemTemp.createTempSync('disease_pack'),
    );
    final database = sqlite3.open(pack.packPath);
    try {
      database.execute(
        File('../../knowledge_packs/schema/disease_pack_v2.sql')
            .readAsStringSync(),
      );
      _fill(database);
      for (final statement in sql) {
        database.execute(statement);
      }
    } finally {
      database.close();
    }
    pack.writeManifest();
    return pack;
  }

  /// A manifest for the pack file as it is now.
  Map<String, Object?> manifest() {
    final bytes = File(packPath).readAsBytesSync();
    return {
      'packId': 'croptimum.disease',
      'packVersion': '0.0.1',
      'schemaVersion': 2,
      'kbVersion': 'test',
      'createdAt': '2026-01-01T00:00:00.000Z',
      'reviewStatus': 'unreviewed',
      'rightsStatus': 'unconfirmed',
      'coverage': {'subjects': 1},
      'inputs': {'commit': 'test'},
      'files': [
        {
          'path': 'disease_pack.sqlite',
          'bytes': bytes.length,
          'sha256': sha256.convert(bytes).toString(),
        },
      ],
    };
  }

  /// Writes the manifest, after [edit] has changed it.
  void writeManifest([void Function(Map<String, Object?> manifest)? edit]) {
    final content = manifest();
    edit?.call(content);
    File(manifestPath).writeAsStringSync(jsonEncode(content));
  }

  Future<DiseasePack> open() => DiseasePack.open(packPath, manifestPath);

  void delete() => directory.deleteSync(recursive: true);

  static void _fill(Database database) {
    database.execute('''
      INSERT INTO pack_info VALUES
        ('packId', 'croptimum.disease'), ('packVersion', '0.0.1'),
        ('kbVersion', 'test'), ('reviewStatus', 'unreviewed'),
        ('schemaVersion', '2'), ('createdAt', '2026-01-01T00:00:00.000Z');
      INSERT INTO source VALUES
        ('page', 'Test page', 'Test publisher', 'https://example.test/page',
         'v1', '${'a' * 64}', '2026-08-25T00:00:00.000Z'),
        ('ontology', 'Test ontology', 'Test team', 'urn:test:ontology',
         'v2', '${'b' * 64}', '2026-08-27T00:00:00.000Z');
    ''');

    void subject(
      String id,
      String crop,
      String name,
      List<String> aliases, {
      String? label,
      bool pest = false,
      bool healthy = false,
    }) {
      database.execute(
        'INSERT INTO subject VALUES (?, ?, ?, NULL, ?, ?, ?, ?)',
        [
          id,
          crop,
          name,
          label,
          pest ? 1 : 0,
          healthy ? 1 : 0,
          label == null ? 0 : 1,
        ],
      );
      for (final alias in {name.toLowerCase(), ...aliases}) {
        database
          ..execute('INSERT INTO subject_alias VALUES (?, ?)', [id, alias])
          ..execute(
            'INSERT INTO alias_fts (alias_norm, subject_id) VALUES (?, ?)',
            [alias, id],
          );
      }
    }

    subject('TOM_EARLY_BLIGHT', 'tomato', 'Tomato early blight', [
      'early blight',
      'target ring disease',
    ], label: 'Tomato___Early_blight');
    subject('TOM_LATE_BLIGHT', 'tomato', 'Tomato late blight', [
      'late blight',
    ], label: 'Tomato___Late_blight');
    subject('POT_LATE_BLIGHT', 'potato', 'Potato late blight', [
      'late blight',
    ], label: 'Potato___Late_blight');
    subject(
      'TOM_MITES',
      'tomato',
      'Spider mite',
      ['mites'],
      label: 'Tomato___Spider_mites',
      pest: true,
    );
    subject('TOM_HEALTHY', 'tomato', 'Healthy tomato foliage', [
      'healthy',
    ], healthy: true);
    subject('TOM_WILT_B', 'tomato', 'Second wilt', ['shared wilt']);
    subject('TOM_WILT_A', 'tomato', 'First wilt', ['shared wilt']);
    for (var i = 1; i <= 6; i++) {
      subject('TOM_SPOT_$i', 'tomato', 'Spot number $i', ['common spot']);
    }
    // Six short aliases for one subject rank above the other subject's one.
    subject('TOM_ROT_MANY', 'tomato', 'Rot a', [
      'rot b',
      'rot c',
      'rot d',
      'rot e',
      'rot f',
    ]);
    subject(
      'TOM_ROT_OTHER',
      'tomato',
      'A much longer name for another rot',
      [],
    );

    var rowId = 0;
    void passage(
      String id,
      String section,
      int ordinal, {
      String subjectId = 'TOM_EARLY_BLIGHT',
    }) {
      rowId++;
      database.execute(
        'INSERT INTO passage VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          rowId,
          id,
          subjectId,
          'tomato',
          section,
          ordinal,
          'Synthetic text of $id.',
          'c' * 64,
          'page',
        ],
      );
    }

    // Inserted out of order; "symptoms-a" and "symptoms-b" share an ordinal.
    passage('symptoms-late', 'symptoms', 2);
    passage('symptoms-b', 'symptoms', 1);
    passage('symptoms-a', 'symptoms', 1);
    passage('control', 'cultural_control', 0);
    passage('prevention', 'prevention', 0);
    passage('chemical', 'chemical_control', 0);
    passage('other-subject', 'symptoms', 0, subjectId: 'TOM_LATE_BLIGHT');

    database.execute('''
      INSERT INTO distinction VALUES
        ('TOM_EARLY_BLIGHT', 'TOM_LATE_BLIGHT', 'Synthetic difference.',
         'ontology');
      INSERT INTO treatment VALUES
        ('TOM_EARLY_BLIGHT', 'tomato', 1, 'Testathrin 1% EC',
         '["Testathrin"]', NULL, NULL, 'Soil drench', '3 g/10 m2', NULL, NULL,
         NULL, NULL, NULL, 9, 'Test virus', 'page'),
        ('TOM_EARLY_BLIGHT', 'tomato', 0, 'Testazole 10% + Testacin 5% WP',
         '["Testazole", "Testacin"]', 'T1', '5 g', NULL, NULL, '100 g', '200',
         '7-10', '05', 'At most three times.', 9, NULL, 'page');
    ''');
  }
}
