part of 'disease_pack.dart';

/// [DiseaseKnowledge] read from a [DiseasePack].
final class SqliteDiseaseKnowledge implements DiseaseKnowledge {
  /// Reads from an open pack, which the caller closes.
  SqliteDiseaseKnowledge(this._pack);

  /// Longest normalised topic that is looked up, in Unicode code points.
  static const int maxTopicLength = 256;

  static const String _subjectColumns =
      's.subject_id, s.crop, s.display_name, s.is_pest, s.is_healthy, '
      's.has_visual_class';

  static const String _sourceColumns =
      'o.source_id, o.title, o.publisher, o.url, o.version, '
      'o.sha256 AS source_sha256, o.retrieved_at';

  final DiseasePack _pack;

  @override
  Future<PackInfo> packInfo() async => _pack.info;

  @override
  Future<SubjectResolution> resolve(String topic, Crop crop) async {
    _pack._database.ensureOpen();
    final name = normalizeName(topic);
    if (name.isEmpty || name.runes.length > maxTopicLength) {
      return const NotFound();
    }

    var matches = _pack._database.select(
      'SELECT $_subjectColumns FROM subject_alias a '
      'JOIN subject s ON s.subject_id = a.subject_id '
      'WHERE a.alias_norm = ? AND s.crop = ? ORDER BY s.subject_id',
      [name, crop.wireName],
      _subject,
    );
    final query = matches.isEmpty ? buildMatchQuery(name) : null;
    if (query != null) {
      matches = _pack._database.select(
        'SELECT $_subjectColumns FROM alias_fts '
        'JOIN subject s ON s.subject_id = alias_fts.subject_id '
        'WHERE alias_fts MATCH ? AND s.crop = ? '
        'ORDER BY bm25(alias_fts), s.subject_id',
        [query, crop.wireName],
        _subject,
      );
    }

    // A subject matches once per alias. Cut to the limit only after removing
    // the repeats, or one subject's aliases could hide the others.
    final bySubject = <String, Subject>{};
    for (final subject in matches) {
      bySubject.putIfAbsent(subject.subjectId, () => subject);
    }
    final subjects = bySubject.values.take(Ambiguous.maxSubjects).toList();
    return switch (subjects) {
      [] => const NotFound(),
      [final subject] => Resolved(subject),
      _ => Ambiguous(subjects),
    };
  }

  @override
  Future<Subject?> subjectForVisualLabel(String visualLabel) async =>
      _pack._database.select(
        'SELECT $_subjectColumns FROM subject s WHERE s.visual_label = ?',
        [visualLabel],
        _subject,
      ).firstOrNull;

  @override
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  }) async {
    if (sections.isEmpty) {
      throw PortException(
        PortErrorCode.invalidArgument,
        'sections must not be empty',
      );
    }
    if (limit < 1) {
      throw PortException(
        PortErrorCode.invalidArgument,
        'limit must be at least 1',
      );
    }
    final wanted = [for (final section in sections.toSet()) section.wireName];
    final placeholders = List.filled(wanted.length, '?').join(', ');
    final ranks = [
      for (var rank = 0; rank < wanted.length; rank++) 'WHEN ? THEN $rank',
    ].join(' ');

    // LEFT JOIN, so a passage with no source is reported, not silently dropped.
    return List.unmodifiable(
      _pack._database.select(
        'SELECT p.passage_id, p.subject_id, p.crop, p.section, p.body, '
        '$_sourceColumns FROM passage p '
        'LEFT JOIN source o ON o.source_id = p.source_id '
        'WHERE p.subject_id = ? AND p.crop = ? '
        'AND p.section IN ($placeholders) '
        'ORDER BY CASE p.section $ranks END, p.ordinal, p.passage_id LIMIT ?',
        [subjectId, crop.wireName, ...wanted, ...wanted, limit],
        _passage,
      ),
    );
  }

  @override
  Future<Distinction?> distinction(String subjectA, String subjectB) async =>
      _distinction(subjectA, subjectB) ?? _distinction(subjectB, subjectA);

  @override
  Future<List<Treatment>> treatments({
    required String subjectId,
    required Crop crop,
  }) async => List.unmodifiable(
    _pack._database.select(
      'SELECT t.*, $_sourceColumns FROM treatment t '
      'LEFT JOIN source o ON o.source_id = t.source_id '
      'WHERE t.subject_id = ? AND t.crop = ? ORDER BY t.ordinal',
      [subjectId, crop.wireName],
      _treatment,
    ),
  );

  static Treatment _treatment(Map<String, Object?> row) => Treatment(
    subjectId: row.text('subject_id'),
    crop: row.wire('crop', Crop.fromWire),
    product: row.text('product'),
    actives: row.textList('actives'),
    dilutionPer16L: row.textOrNull('dilution_per_16l'),
    dilutionOrTreatment: row.textOrNull('dilution_or_treatment'),
    rate: row.textOrNull('rate_single'),
    intervalDays: row.textOrNull('interval_days'),
    preHarvestDays: row.textOrNull('phi_days'),
    remarks: row.textOrNull('remarks'),
    vectorOf: row.textOrNull('vector_of'),
    source: _source(row),
  );

  Distinction? _distinction(String subjectA, String subjectB) =>
      _pack._database.select(
        'SELECT d.subject_a, d.subject_b, d.text, $_sourceColumns '
        'FROM distinction d LEFT JOIN source o ON o.source_id = d.source_id '
        'WHERE d.subject_a = ? AND d.subject_b = ?',
        [subjectA, subjectB],
        _toDistinction,
      ).firstOrNull;

  static Distinction _toDistinction(Map<String, Object?> row) {
    final subjectA = row.text('subject_a');
    final subjectB = row.text('subject_b');
    if (subjectA == subjectB) {
      throw PortException(
        PortErrorCode.corrupt,
        'a stored distinction is of a subject with itself',
      );
    }
    return Distinction(
      subjectA: subjectA,
      subjectB: subjectB,
      text: row.body('text'),
      source: _source(row),
    );
  }

  static Subject _subject(Map<String, Object?> row) => Subject(
    subjectId: row.text('subject_id'),
    crop: row.wire('crop', Crop.fromWire),
    displayName: row.text('display_name'),
    isPest: row.flag('is_pest'),
    isHealthy: row.flag('is_healthy'),
    hasVisualClass: row.flag('has_visual_class'),
  );

  static Passage _passage(Map<String, Object?> row) => Passage(
    passageId: row.text('passage_id'),
    subjectId: row.text('subject_id'),
    crop: row.wire('crop', Crop.fromWire),
    section: row.wire('section', GuidanceSection.fromWire),
    body: row.body('body'),
    source: _source(row),
  );

  static Source _source(Map<String, Object?> row) => Source(
    sourceId: row.text('source_id'),
    title: row.text('title'),
    publisher: row.text('publisher'),
    url: row.text('url'),
    version: row.text('version'),
    sha256: row.digest('source_sha256'),
    retrievedAt: row.utcTime('retrieved_at'),
  );
}
