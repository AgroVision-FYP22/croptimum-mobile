import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../disease/pack_database.dart';
import '../disease/stored_row.dart';
import '../disease/text_normalizer.dart';
import 'verified_pack.dart';

/// [SoilKnowledge] read from `soil_knowledge.sqlite`, checked against its
/// manifest when opened.
final class SqliteSoilKnowledge implements SoilKnowledge {
  SqliteSoilKnowledge._(this._pack, this._sources);

  static const PackSpec spec = PackSpec(
    packId: 'croptimum.soil.knowledge',
    kind: 'soil knowledge',
    tables: [
      'pack_info',
      'source',
      'crop',
      'crop_alias',
      'schedule',
      'schedule_crop',
      'application',
      'lime_rate',
      'passage',
    ],
    fullTextTables: ['passage_fts'],
  );

  /// Longest normalised crop name or query that is looked up, in code points.
  static const int maxQueryLength = 512;

  /// Most words of a query that are searched for.
  static const int maxQueryWords = 16;

  /// Most passages one search returns.
  static const int maxSearchLimit = 20;

  final VerifiedPack _pack;
  final Map<String, SoilSource> _sources;

  PackDatabase get _db => _pack.database;

  /// Verifies the pack at [packPath] against [manifestPath] and opens it.
  ///
  /// Throws `PortException`, as [VerifiedPack.open] does.
  static Future<SqliteSoilKnowledge> open(
    String packPath,
    String manifestPath,
  ) async {
    final pack = await VerifiedPack.open(packPath, manifestPath, spec);
    try {
      final sources = {
        for (final source in pack.database.select(
          'SELECT source_id, title, publisher, url, snapshot_date, sha256 '
          'FROM source ORDER BY source_id',
          const [],
          readSource,
        ))
          source.sourceId: source,
      };
      return SqliteSoilKnowledge._(pack, sources);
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
  Future<List<SoilCrop>> resolveCrop(String name) async {
    _db.ensureOpen();
    final normal = normalizeName(name);
    if (normal.isEmpty || normal.runes.length > maxQueryLength) return const [];

    // The exact name first; then a plural made singular ("tomatoes").
    final candidates = [
      normal,
      if (normal.endsWith('oes') || normal.endsWith('ies'))
        normal.substring(0, normal.length - 2),
      if (normal.endsWith('s')) normal.substring(0, normal.length - 1),
    ];
    for (final candidate in candidates) {
      final crops = _db.select(
        'SELECT c.crop_id, c.display_name, c.ph_min_tenths, c.ph_max_tenths, '
        'c.ph_quote, c.ph_source_id FROM crop_alias a '
        'JOIN crop c ON c.crop_id = a.crop_id '
        'WHERE a.alias_norm = ? ORDER BY c.crop_id',
        [candidate],
        _crop,
      );
      if (crops.isNotEmpty) return List.unmodifiable(crops);
    }
    return const [];
  }

  @override
  Future<List<SoilCropName>> cropNames() async {
    _db.ensureOpen();
    return List.unmodifiable(
      _db.select(
        'SELECT alias_norm, crop_id FROM crop_alias '
        'ORDER BY alias_norm, crop_id',
        const [],
        (row) => (name: row.text('alias_norm'), cropId: row.text('crop_id')),
      ),
    );
  }

  @override
  Future<List<FertilizerSchedule>> schedules(String cropId) async {
    _db.ensureOpen();
    final rows = _db.select(
      'SELECT s.* FROM schedule_crop sc '
      'JOIN schedule s ON s.schedule_id = sc.schedule_id '
      'WHERE sc.crop_id = ? ORDER BY s.ordinal, s.schedule_id',
      [cropId],
      (row) => row,
    );
    return List.unmodifiable([for (final row in rows) _schedule(row)]);
  }

  @override
  Future<List<LimeRate>> limeRates() async {
    _db.ensureOpen();
    return List.unmodifiable(
      _db.select(
        'SELECT ph_tenths, texture, kg_ha, source_id FROM lime_rate '
        'ORDER BY ph_tenths, texture',
        const [],
        (row) => LimeRate(
          phTenths: row.integer('ph_tenths'),
          texture: switch (row.text('texture')) {
            'sandy_loam' => LimeTexture.sandyLoam,
            'loam' => LimeTexture.loam,
            'clay_loam' => LimeTexture.clayLoam,
            _ => throw corrupt('the stored texture is invalid'),
          },
          kgPerHectare: row.integer('kg_ha'),
          source: _source(row.text('source_id')),
        ),
      ),
    );
  }

  @override
  Future<List<SoilPassage>> search(String query, {required int limit}) async {
    _db.ensureOpen();
    if (limit < 1 || limit > maxSearchLimit) {
      throw ArgumentError.value(limit, 'limit', 'must be 1 to $maxSearchLimit');
    }
    final match = buildAnyWordQuery(query);
    if (match == null) return const [];
    return List.unmodifiable(
      _db.select(
        'SELECT p.row_id, p.source_id, p.heading, p.body, p.sha256 '
        'FROM passage_fts JOIN passage p ON p.row_id = passage_fts.rowid '
        'WHERE passage_fts MATCH ? '
        'ORDER BY bm25(passage_fts, 2.0, 1.0), p.row_id LIMIT ?',
        [match, limit],
        (row) => SoilPassage(
          passageId: row.integer('row_id'),
          heading: row.text('heading'),
          body: row.body('body'),
          sha256: row.digest('sha256'),
          source: _source(row.text('source_id')),
        ),
      ),
    );
  }

  SoilCrop _crop(Map<String, Object?> row) {
    final min = row.optionalInt('ph_min_tenths');
    final max = row.optionalInt('ph_max_tenths');
    PhRange? range;
    if (min != null && max != null) {
      final sourceId = row.optionalText('ph_source_id');
      final quote = row.optionalText('ph_quote');
      if (sourceId == null || quote == null || min > max) {
        throw corrupt('the stored pH range is incomplete');
      }
      range = PhRange(
        minTenths: min,
        maxTenths: max,
        quote: quote,
        source: _source(sourceId),
      );
    } else if (min != null || max != null) {
      throw corrupt('the stored pH range is incomplete');
    }
    return SoilCrop(
      cropId: row.text('crop_id'),
      displayName: row.text('display_name'),
      phRange: range,
    );
  }

  FertilizerSchedule _schedule(Map<String, Object?> row) {
    final scheduleId = row.text('schedule_id');
    final amounts = _db.select(
      'SELECT stage_ordinal, stage, fertilizer, amount_tenths, '
      'soil_test_advised, cell_text FROM application '
      'WHERE schedule_id = ? ORDER BY stage_ordinal',
      [scheduleId],
      (row) => row,
    );
    final stages = <int, (String, List<FertilizerAmount>)>{};
    for (final amount in amounts) {
      final ordinal = amount.integer('stage_ordinal');
      final stage = stages.putIfAbsent(
        ordinal,
        () => (amount.text('stage'), <FertilizerAmount>[]),
      );
      stage.$2.add(
        FertilizerAmount(
          fertilizer: _fertilizer(amount.text('fertilizer')),
          amountTenths: _positive(amount.optionalInt('amount_tenths')),
          soilTestAdvised: amount.flag('soil_test_advised'),
          cellText: amount.text('cell_text'),
        ),
      );
    }
    if (stages.isEmpty) throw corrupt('schedule $scheduleId has no amounts');

    List<String>? csv(String column) {
      final value = row.optionalText(column);
      return value == null || value.isEmpty ? null : value.split(',');
    }

    return FertilizerSchedule(
      scheduleId: scheduleId,
      label: row.text('label'),
      unit: switch (row.text('unit')) {
        'kg_ha' => ScheduleUnit.kgPerHectare,
        'g_plant' => ScheduleUnit.gramsPerPlant,
        _ => throw corrupt('the stored unit is invalid'),
      },
      source: _source(row.text('source_id')),
      locator: row.text('locator'),
      note: _blankToNull(row.optionalText('note')),
      conditions: ScheduleConditions(
        zones: csv('zones')?.map(_zone).toSet(),
        water: switch (_blankToNull(row.optionalText('water'))) {
          null => null,
          'irrigated' => WaterRegime.irrigated,
          'rainfed' => WaterRegime.rainfed,
          _ => throw corrupt('the stored water regime is invalid'),
        },
        cropping: switch (_blankToNull(row.optionalText('cropping'))) {
          null => null,
          'upland' => CroppingSystem.upland,
          'rice_based' => CroppingSystem.riceBased,
          _ => throw corrupt('the stored cropping system is invalid'),
        },
        districts: csv('districts'),
        excludedDistricts: csv('excluded_districts'),
        growthHabit: switch (_blankToNull(row.optionalText('growth_habit'))) {
          null => null,
          'pole' => GrowthHabit.pole,
          'bush' => GrowthHabit.bush,
          _ => throw corrupt('the stored growth habit is invalid'),
        },
        varietyAgeTenthsMonths: row.optionalInt('variety_age_tenths'),
      ),
      stages: [
        for (final MapEntry(key: ordinal, value: (label, list))
            in stages.entries)
          FertilizerStage(
            ordinal: ordinal,
            label: label,
            amounts: list
              ..sort((a, b) => a.fertilizer.index - b.fertilizer.index),
          ),
      ],
    );
  }

  SoilSource _source(String sourceId) =>
      _sources[sourceId] ?? (throw corrupt('source $sourceId is missing'));
}

/// Reads a `source` row of either soil pack. Not exported.
SoilSource readSource(Map<String, Object?> row) {
  final date = row.text('snapshot_date');
  final DateTime? snapshot;
  if (date == 'unknown') {
    snapshot = null;
  } else {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date);
    if (match == null) throw corrupt('the stored snapshot_date is invalid');
    snapshot = DateTime.utc(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }
  return SoilSource(
    sourceId: row.text('source_id'),
    title: row.text('title'),
    publisher: row.text('publisher'),
    url: row.text('url'),
    snapshotDate: snapshot,
    sha256: row.digest('sha256'),
  );
}

/// Reads a stored climatic zone. Not exported.
ClimaticZone readZone(String wire) => _zone(wire);

ClimaticZone _zone(String wire) => switch (wire) {
  'wet' => ClimaticZone.wet,
  'intermediate' => ClimaticZone.intermediate,
  'dry' => ClimaticZone.dry,
  _ => throw corrupt('the stored zone is invalid'),
};

Fertilizer _fertilizer(String wire) => switch (wire) {
  'urea' => Fertilizer.urea,
  'tsp' => Fertilizer.tsp,
  'mop' => Fertilizer.mop,
  'zinc_sulphate' => Fertilizer.zincSulphate,
  'kieserite' => Fertilizer.kieserite,
  _ => throw corrupt('the stored fertilizer is invalid'),
};

int? _positive(int? value) {
  if (value != null && value <= 0) throw corrupt('a stored amount is not > 0');
  return value;
}

String? _blankToNull(String? value) =>
    value == null || value.isEmpty ? null : value;

// Words that say nothing about a soil topic. A passage matched on them alone
// would rank by chance.
const Set<String> _stopWords = {
  'a',
  'about',
  'after',
  'all',
  'am',
  'an',
  'and',
  'any',
  'are',
  'as',
  'at',
  'be',
  'before',
  'best',
  'but',
  'by',
  'can',
  'could',
  'did',
  'do',
  'does',
  'for',
  'from',
  'get',
  'good',
  'had',
  'has',
  'have',
  'how',
  'i',
  'if',
  'in',
  'into',
  'is',
  'it',
  'its',
  'me',
  'much',
  'my',
  'need',
  'of',
  'on',
  'or',
  'our',
  'should',
  'so',
  'some',
  'tell',
  'than',
  'that',
  'the',
  'their',
  'them',
  'then',
  'there',
  'these',
  'they',
  'this',
  'to',
  'use',
  'was',
  'we',
  'what',
  'when',
  'where',
  'which',
  'who',
  'why',
  'will',
  'with',
  'would',
  'you',
  'your',
};

final RegExp _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// An FTS5 MATCH string that any topical word of [query] satisfies, or null if
/// it has none. Every word is quoted, so nothing typed is read as syntax.
String? buildAnyWordQuery(String query) {
  final normal = normalizeName(query);
  if (normal.runes.length > SqliteSoilKnowledge.maxQueryLength) return null;
  final words = <String>{
    for (final match in _word.allMatches(normal))
      if (!_stopWords.contains(match[0]) && match[0]!.length > 1) match[0]!,
  }.take(SqliteSoilKnowledge.maxQueryWords);
  if (words.isEmpty) return null;
  return words.map((word) => '"$word"').join(' OR ');
}
