import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_pack.dart';
import 'fts_query.dart';
import 'text_normalizer.dart';

/// [DiseaseKnowledge] read from a [DiseasePack].
final class SqliteDiseaseKnowledge implements DiseaseKnowledge {
  /// Reads from an open pack, which the caller closes.
  SqliteDiseaseKnowledge(this._pack);

  /// Longest normalised topic that is looked up.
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
    _pack.ensureOpen();
    final name = normalizeName(topic);
    if (name.isEmpty || name.length > maxTopicLength) return const NotFound();

    var matches = _pack.select(
      'SELECT $_subjectColumns FROM subject_alias a '
      'JOIN subject s ON s.subject_id = a.subject_id '
      'WHERE a.alias_norm = ? AND s.crop = ? ORDER BY s.subject_id',
      [name, crop.wireName],
      _subject,
    );
    final query = matches.isEmpty ? buildMatchQuery(name) : null;
    if (query != null) {
      matches = _pack.select(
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
      _pack.select(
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
      _pack.select(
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

  Distinction? _distinction(String subjectA, String subjectB) => _pack.select(
    'SELECT d.subject_a, d.subject_b, d.text, $_sourceColumns '
    'FROM distinction d LEFT JOIN source o ON o.source_id = d.source_id '
    'WHERE d.subject_a = ? AND d.subject_b = ?',
    [subjectA, subjectB],
    (row) => Distinction(
      subjectA: row['subject_a'] as String,
      subjectB: row['subject_b'] as String,
      text: row['text'] as String,
      source: _source(row),
    ),
  ).firstOrNull;

  static Subject _subject(Map<String, Object?> row) => Subject(
    subjectId: row['subject_id'] as String,
    crop: Crop.fromWire(row['crop'] as String, 'subject.crop'),
    displayName: row['display_name'] as String,
    isPest: _flag(row, 'is_pest'),
    isHealthy: _flag(row, 'is_healthy'),
    hasVisualClass: _flag(row, 'has_visual_class'),
  );

  static Passage _passage(Map<String, Object?> row) => Passage(
    passageId: row['passage_id'] as String,
    subjectId: row['subject_id'] as String,
    crop: Crop.fromWire(row['crop'] as String, 'passage.crop'),
    section: GuidanceSection.fromWire(
      row['section'] as String,
      'passage.section',
    ),
    body: row['body'] as String,
    source: _source(row),
  );

  static Source _source(Map<String, Object?> row) => Source(
    sourceId: row['source_id'] as String,
    title: row['title'] as String,
    publisher: row['publisher'] as String,
    url: row['url'] as String,
    version: row['version'] as String,
    sha256: row['source_sha256'] as String,
    retrievedAt: DateTime.parse(row['retrieved_at'] as String),
  );

  static bool _flag(Map<String, Object?> row, String column) =>
      switch (row[column]) {
        0 => false,
        1 => true,
        _ => throw ArgumentError('$column must be 0 or 1'),
      };
}
