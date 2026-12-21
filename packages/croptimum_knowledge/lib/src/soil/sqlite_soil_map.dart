import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../disease/pack_database.dart';
import '../disease/stored_row.dart';
import 'sqlite_soil_knowledge.dart' show readSource, readZone;
import 'verified_pack.dart';

/// [SoilMap] read from `soil_map.sqlite`, checked against its manifest when
/// opened.
///
/// The grid's origin is its north-west corner; `cell_id = row * cols + col`.
final class SqliteSoilMap implements SoilMap {
  SqliteSoilMap._(
    this._pack,
    this._grid,
    this._zones,
    this._soilSource,
    this._zoneSource,
  );

  static const PackSpec spec = PackSpec(
    packId: 'croptimum.soil.map',
    kind: 'soil map',
    tables: ['pack_info', 'source', 'zone', 'soil_cell'],
  );

  static const String soilSourceId = 'lk-national-soil-database';
  static const String zoneSourceId = 'lk-agro-ecological-regions';

  // Column prefixes, in SoilProperty order.
  static const Map<SoilProperty, String> _columns = {
    SoilProperty.ph: 'ph',
    SoilProperty.cec: 'cec',
    SoilProperty.clay: 'clay',
    SoilProperty.sand: 'sand',
    SoilProperty.silt: 'silt',
    SoilProperty.organicCarbon: 'oc',
    SoilProperty.bulkDensity: 'bd',
    SoilProperty.fieldCapacity: 'fc',
    SoilProperty.wiltingPoint: 'wp',
  };

  final VerifiedPack _pack;
  final _Grid _grid;
  final Map<int, AgroZone> _zones;
  final SoilSource _soilSource;
  final SoilSource _zoneSource;

  PackDatabase get _db => _pack.database;

  /// Verifies the pack at [packPath] against [manifestPath] and opens it.
  ///
  /// Throws `PortException`, as [VerifiedPack.open] does.
  static Future<SqliteSoilMap> open(
    String packPath,
    String manifestPath,
  ) async {
    final pack = await VerifiedPack.open(packPath, manifestPath, spec);
    try {
      final grid = _Grid.from(pack.values);
      final db = pack.database;
      final sources = {
        for (final source in db.select(
          'SELECT source_id, title, publisher, url, snapshot_date, sha256 '
          'FROM source',
          const [],
          readSource,
        ))
          source.sourceId: source,
      };
      final zones = {
        for (final (id, zone) in db.select(
          'SELECT zone_id, code, climatic_zone, elevation_band, terrain, '
          'major_soil, rainfall_mm FROM zone',
          const [],
          (row) => (
            row.integer('zone_id'),
            AgroZone(
              code: row.text('code'),
              climaticZone: readZone(row.text('climatic_zone')),
              elevationBand: row.text('elevation_band'),
              terrain: row.optionalText('terrain'),
              majorSoil: row.optionalText('major_soil'),
              rainfallMm: row.optionalInt('rainfall_mm'),
            ),
          ),
        ))
          id: zone,
      };
      return SqliteSoilMap._(
        pack,
        grid,
        zones,
        sources[soilSourceId] ?? (throw corrupt('the soil source is missing')),
        sources[zoneSourceId] ?? (throw corrupt('the zone source is missing')),
      );
    } catch (_) {
      pack.database.close();
      rethrow;
    }
  }

  /// Releases the database.
  void close() => _db.close();

  @override
  Future<PackInfo> packInfo() async {
    _db.ensureOpen();
    return _pack.info;
  }

  @override
  Future<SoilCell?> cellAt(GeoLocation location) async {
    _db.ensureOpen();
    final cellId = _grid.cellId(location.latitude, location.longitude);
    if (cellId == null) return null;
    final rows = _db.select('SELECT * FROM soil_cell WHERE cell_id = ?', [
      cellId,
    ], (row) => row);
    if (rows.isEmpty) return null;
    final row = rows.single;
    final zoneId = row.optionalInt('zone_id');
    final zone = zoneId == null
        ? null
        : _zones[zoneId] ?? (throw corrupt('zone $zoneId is missing'));
    return SoilCell(
      cellId: cellId,
      zone: zone,
      values: {
        for (final MapEntry(key: property, value: prefix) in _columns.entries)
          property: [
            for (var depth = 1; depth <= SoilDepth.values.length; depth++)
              row.optionalInt('${prefix}_$depth'),
          ],
      },
      source: _soilSource,
      zoneSource: _zoneSource,
    );
  }
}

final class _Grid {
  _Grid(this.originLon, this.originLat, this.resolution, this.cols, this.rows);

  factory _Grid.from(Map<String, String> values) {
    double real(String key) {
      final value = double.tryParse(values[key] ?? '');
      if (value == null || !value.isFinite) throw corrupt('pack_info $key');
      return value;
    }

    int count(String key) {
      final value = int.tryParse(values[key] ?? '');
      if (value == null || value < 1) throw corrupt('pack_info $key');
      return value;
    }

    final grid = _Grid(
      real('gridOriginLon'),
      real('gridOriginLat'),
      real('gridResolution'),
      count('gridCols'),
      count('gridRows'),
    );
    if (grid.resolution <= 0) throw corrupt('pack_info gridResolution');
    return grid;
  }

  final double originLon;
  final double originLat;
  final double resolution;
  final int cols;
  final int rows;

  int? cellId(double latitude, double longitude) {
    final col = ((longitude - originLon) / resolution).floor();
    final row = ((originLat - latitude) / resolution).floor();
    if (col < 0 || col >= cols || row < 0 || row >= rows) return null;
    return row * cols + col;
  }
}
