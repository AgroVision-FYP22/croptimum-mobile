import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

const String _digest =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// A tiny soil pack built from the real schema, in a temporary directory.
final class SoilTestPack {
  SoilTestPack._(this.directory, this.fileName, this.packId);

  final Directory directory;
  final String fileName;
  final String packId;

  String get packPath => '${directory.path}/$fileName';
  String get manifestPath => '${directory.path}/manifest.json';

  /// A knowledge pack with okra (one schedule) and paddy (two variants).
  static SoilTestPack knowledge({List<String> sql = const []}) => _build(
    'soil_knowledge.sqlite',
    'croptimum.soil.knowledge',
    'soil_knowledge_v1.sql',
    [_knowledgeRows, ...sql],
  );

  /// A 3 × 2 map whose origin is (80.0 E, 8.0 N) at 0.5 degrees.
  static SoilTestPack map({List<String> sql = const []}) => _build(
    'soil_map.sqlite',
    'croptimum.soil.map',
    'soil_map_v1.sql',
    [_mapRows, ...sql],
  );

  static SoilTestPack _build(
    String fileName,
    String packId,
    String schema,
    List<String> sql,
  ) {
    final pack = SoilTestPack._(
      Directory.systemTemp.createTempSync('soil_pack'),
      fileName,
      packId,
    );
    final database = sqlite3.open(pack.packPath);
    try {
      database.execute(
        File('../../knowledge_packs/schema/$schema').readAsStringSync(),
      );
      database.execute(
        "INSERT INTO pack_info VALUES ('packId', '$packId'), "
        "('schemaVersion', '1'), ('packVersion', '0.0.1'), "
        "('kbVersion', 'test'), ('reviewStatus', 'unreviewed')",
      );
      for (final statement in sql) {
        database.execute(statement);
      }
    } finally {
      database.close();
    }
    pack.writeManifest();
    return pack;
  }

  Map<String, Object?> manifest() {
    final bytes = File(packPath).readAsBytesSync();
    return {
      'packId': packId,
      'packVersion': '0.0.1',
      'schemaVersion': 1,
      'kbVersion': 'test',
      'createdAt': '2026-01-01T00:00:00Z',
      'reviewStatus': 'unreviewed',
      'rightsStatus': 'unconfirmed',
      'coverage': <String, Object?>{},
      'inputs': <String, Object?>{},
      'files': [
        {
          'path': fileName,
          'bytes': bytes.length,
          'sha256': sha256.convert(bytes).toString(),
        },
      ],
    };
  }

  void writeManifest([void Function(Map<String, Object?> manifest)? edit]) {
    final content = manifest();
    edit?.call(content);
    File(manifestPath).writeAsStringSync(jsonEncode(content));
  }

  void delete() => directory.deleteSync(recursive: true);
}

const String _knowledgeRows =
    '''
INSERT INTO source VALUES
  ('kb:okra', 'Okra', 'DOA', 'https://doa.gov.lk/okra/', '2026-08-27', '$_digest'),
  ('kb:paddy', 'Paddy', 'DOA', 'https://doa.gov.lk/paddy/', 'unknown', '$_digest'),
  ('fao', 'FAO Table 38', 'FAO', 'https://example.org/fao', '2026-08-27', '$_digest');
INSERT INTO crop VALUES
  ('okra', 'Okra', 55, 68, 'best range 5.5–6.8', 'kb:okra'),
  ('paddy', 'Paddy', NULL, NULL, NULL, NULL);
INSERT INTO crop_alias VALUES ('okra', 'okra'), ('ladies fingers', 'okra'),
  ('paddy', 'paddy'), ('rice', 'paddy'), ('tomato', 'okra');
INSERT INTO schedule VALUES
  ('okra', 1, 'All areas', 'kg_ha', 'kb:okra', 'okra.md#table0',
   NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  ('paddy-wz-35', 2, 'Wet zone, irrigated, 3.5 month', 'kg_ha', 'kb:paddy',
   'paddy.md#table1', 'wet', 'irrigated', NULL, NULL, 'Badulla', NULL, 35,
   'One zinc cell is blank.'),
  ('paddy-dz-35', 3, 'Dry zone, 3.5 month', 'kg_ha', 'kb:paddy',
   'paddy.md#table2', 'intermediate,dry', 'irrigated', 'upland',
   'Ampara,Polonnaruwa', NULL, 'pole', 35, NULL);
INSERT INTO schedule_crop VALUES ('okra', 'okra'), ('paddy-wz-35', 'paddy'),
  ('paddy-dz-35', 'paddy');
INSERT INTO application VALUES
  ('okra', 0, 'Basal', 'tsp', 1950, 1, '195*'),
  ('okra', 0, 'Basal', 'urea', 500, 0, '50'),
  ('okra', 1, 'Top dressing', 'mop', NULL, 0, '–'),
  ('okra', 1, 'Top dressing', 'urea', 10500, 0, '1,050'),
  ('paddy-wz-35', 0, 'Basic', 'tsp', 350, 0, '35'),
  ('paddy-dz-35', 0, 'Basic', 'urea', 250, 0, '25');
INSERT INTO lime_rate VALUES (50, 'loam', 6000, 'fao'),
  (50, 'sandy_loam', 5550, 'fao'), (62, 'loam', 850, 'fao');
INSERT INTO passage VALUES
  (1, 'kb:okra', 'Okra > Organic matter', 0,
   'Add compost before planting to keep the soil loose.', '$_digest'),
  (2, 'kb:paddy', 'Paddy > Liming', 0,
   'Acid soils need dolomite. Apply lime two weeks before planting.', '$_digest');
INSERT INTO passage_fts (rowid, heading, body) VALUES
  (1, 'Okra > Organic matter',
   'Add compost before planting to keep the soil loose.'),
  (2, 'Paddy > Liming',
   'Acid soils need dolomite. Apply lime two weeks before planting.');
''';

const String _mapRows =
    '''
INSERT INTO pack_info VALUES ('gridOriginLon', '80.0'), ('gridOriginLat', '8.0'),
  ('gridResolution', '0.5'), ('gridCols', '3'), ('gridRows', '2');
INSERT INTO source VALUES
  ('lk-national-soil-database', 'Soil', 'p', 'urn:x', '2026-12-05', '$_digest'),
  ('lk-agro-ecological-regions', 'Zones', 'p', 'urn:y', '2026-12-05', '$_digest');
INSERT INTO zone VALUES (1, 'WL3', 'wet', 'low', 'Flat', 'Red Yellow Podzolic',
  'Paddy', 2500);
INSERT INTO soil_cell (cell_id, zone_id, ph_1, ph_2, ph_3, ph_4, ph_5, clay_1, oc_1)
  VALUES (0, 1, 525, 530, 540, 550, 560, 200, 13);
INSERT INTO soil_cell (cell_id, zone_id) VALUES (4, 1);
''';
