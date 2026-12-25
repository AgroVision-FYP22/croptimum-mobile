import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../synthesis/catalog_en.dart';
import '../synthesis/draft.dart';
import '../synthesis/finding_renderer.dart';
import '../synthesis/value_format.dart';
import 'select_findings.dart';

/// The label of a kind of finding, as the phone's own disease guide writes it,
/// so that the farmer and the model read cloud and local results alike. A kind
/// that is not here is shown without a label, because its text stands alone.
const findingLabels = {
  'symptoms': 'Symptoms',
  'damage': 'Damage',
  'cause': 'Cause',
  'conditions': 'When it spreads',
  'control': 'Farm practices',
  'cultural_control': 'Farm practices',
  'prevention': 'Prevention',
  'resistant_varieties': 'Resistant varieties',
};

/// Words the findings of any cloud worker.
///
/// - Findings about one subject stand together, under its heading or what
///   identifies it. Those with one label become one line, in the order given.
/// - Amounts come last, each on its own line, word for word.
/// - Each source has one line that says what it is or how old it is.
final class FindingsRenderer {
  const FindingsRenderer();

  static const _forecastOffset = 19800; // Sri Lanka, UTC+5:30.

  List<Fragment> render(TaskOutcome result, RenderContext context) {
    final taskId = result.correlation.taskId;
    Fragment say(
      String key, [
      Map<String, String> args = const {},
      ClaimKind kind = ClaimKind.limitation,
      List<Citation> citations = const [],
    ]) => Fragment(
      key: key,
      kind: kind,
      taskId: taskId,
      args: args,
      citations: citations,
    );

    final sources = {for (final e in result.evidence) e.id: e};
    final expired = {
      for (final e in result.evidence)
        if (context.policy.assess(e, now: context.now) == Freshness.expired)
          e.id,
    };
    // What a photo showed chose everything else, so it all goes with it.
    if (expired.any((id) => sources[id]!.kind == EvidenceKind.model)) {
      return [say('disease.expired')];
    }
    final shown = selectFindings([
      for (final f in result.findings)
        if (!f.evidenceIds.any(expired.contains)) f,
    ], holdDoses: context.holdDoses);

    List<Citation> cite(Iterable<Finding> findings) => [
      for (final id in {for (final f in findings) ...f.evidenceIds})
        _citation(sources[id]!, context),
    ];
    Fragment fact(
      String key,
      Map<String, String> args,
      Iterable<Finding> from,
    ) => say(key, args, ClaimKind.fact, cite(from));

    final facts = [
      for (final f in shown.findings)
        if (!f.isDose) f,
    ];
    final doses = [
      for (final f in shown.findings)
        if (f.isDose && f.kind != doseNoteKind) f,
    ];
    final notes = [
      for (final f in shown.findings)
        if (f.kind == doseNoteKind && f.isDose) f,
    ];
    return [
      for (final MapEntry(key: subject, value: about) in _grouped(
        facts,
        (f) => f.subject,
      ).entries)
        ..._subject(subject, about, fact),
      for (final MapEntry(key: subject, value: rows) in _grouped(
        doses,
        (f) => f.subject,
      ).entries) ...[
        _amountsHeading(subject, rows, shown.productsListed[subject], fact),
        for (final row in rows)
          fact('disease.product', {'text': row.line}, [row]),
        for (final note in notes)
          if (note.subject == subject)
            fact('disease.product_note', {'text': note.line}, [note]),
      ],
      if (doses.any((f) => f.kind == chemicalControlKind))
        say(
          'disease.product_safety',
          const {},
          ClaimKind.caveat,
          cite(doses.where((f) => f.kind == chemicalControlKind).take(1)),
        ),
      ..._sources(shown.findings, sources, context, say),
      if (expired.isNotEmpty) say('weather.expired'),
      if (shown.shortened) say('finding.more'),
      for (final key in {for (final gap in result.gaps) _gapMessage(gap)})
        say(key),
    ];
  }

  Iterable<Fragment> _subject(
    String subject,
    List<Finding> findings,
    Fragment Function(String, Map<String, String>, Iterable<Finding>) fact,
  ) sync* {
    final name = subject[0].toUpperCase() + subject.substring(1);
    bool labelled(Finding f) =>
        findingLabels.containsKey(f.kind) && f.condition == null;
    // The cloud repeats what was asked. A heading says it better.
    final asked = findings.where(
      (f) => f.text == 'The farmer asked about $subject.',
    );
    final plain = [
      for (final f in findings)
        if (!labelled(f) && !asked.contains(f)) f,
    ];
    final lines = _grouped(findings.where(labelled), (f) => f.kind);
    final identified = plain.any((f) => f.kind == 'identification');
    if (asked.isNotEmpty || (lines.isNotEmpty && !identified)) {
      yield fact('finding.heading', {
        'name': name,
      }, asked.isEmpty ? [lines.values.first.first] : asked);
    }
    for (final f in plain) {
      yield fact('finding.text', {'text': f.line}, [f]);
    }
    final byLabel = <String, List<Finding>>{};
    for (final MapEntry(key: kind, value: some) in lines.entries) {
      byLabel.putIfAbsent(findingLabels[kind]!, () => []).addAll(some);
    }
    for (final MapEntry(key: label, value: some) in byLabel.entries) {
      yield fact('finding.labelled', {
        'label': label,
        'text': _joined([for (final f in some) f.text]),
      }, some);
    }
  }

  Fragment _amountsHeading(
    String subject,
    List<Finding> rows,
    int? listed,
    Fragment Function(String, Map<String, String>, Iterable<Finding>) fact,
  ) {
    final products = rows.where((f) => f.kind == chemicalControlKind);
    if (products.isEmpty) {
      return fact('finding.amounts', {'name': subject}, rows.take(1));
    }
    final onInsect = products.any(
      (f) => f.text.startsWith('This controls the insect that spreads '),
    );
    return fact(onInsect ? 'disease.products_vector' : 'disease.products', {
      'name': subject,
      'shown': '${products.length}',
      'total': '$listed',
    }, products.take(1));
  }

  Iterable<Fragment> _sources(
    List<Finding> shown,
    Map<String, EvidenceReference> sources,
    RenderContext context,
    Fragment Function(String, [Map<String, String>, ClaimKind, List<Citation>])
    say,
  ) sync* {
    final cited = {for (final f in shown) ...f.evidenceIds};
    final documents = <(String, String), List<EvidenceReference>>{};
    for (final id in cited) {
      final source = sources[id]!;
      final citation = _citation(source, context);
      switch (source.kind) {
        case EvidenceKind.model:
          yield say('disease.not_probability', const {}, ClaimKind.caveat, [
            citation,
          ]);
        case EvidenceKind.forecast:
          final issued = citation.shownIssuedAt;
          yield say(
            issued == null ? 'weather.time_unknown' : 'weather.issued',
            {
              if (issued != null)
                'issued': formatLocalTime(issued, _forecastOffset),
            },
            ClaimKind.caveat,
            [citation],
          );
          yield say('weather.grid_cell', const {}, ClaimKind.caveat, [
            citation,
          ]);
        default:
          documents
              .putIfAbsent((source.sourceId, source.sourceVersion), () => [])
              .add(source);
      }
    }
    for (final MapEntry(key: (title, version), value: pages)
        in documents.entries) {
      yield say(
        'finding.source',
        {'title': title, 'version': version},
        ClaimKind.caveat,
        [for (final page in pages) _citation(page, context)],
      );
    }
  }

  /// The wording of a gap. A code without its own gets the general one, so an
  /// unknown code is still said.
  String _gapMessage(String gap) => switch (gap) {
    'disease.low_confidence' => 'disease.uncertain',
    _
        when englishCatalog.messages.containsKey(gap) &&
            englishCatalog.placeholders(gap).isEmpty =>
      gap,
    _ => 'gap.generic',
  };

  Citation _citation(EvidenceReference evidence, RenderContext context) {
    // The cloud's own word on freshness is not used: the Judge compares with
    // the phone's policy.
    final freshness = context.policy.assess(evidence, now: context.now);
    return Citation(
      evidenceId: evidence.id,
      evidenceVersion: evidence.version,
      shownAs: freshness,
      shownIssuedAt: freshness == Freshness.unknown ? null : evidence.issuedAt,
    );
  }
}

/// Puts several texts on one line, as the offline guide does.
String _joined(List<String> texts) {
  final out = StringBuffer(texts.first);
  var last = texts.first;
  for (final text in texts.skip(1)) {
    out.write(RegExp(r'[.!?]$').hasMatch(last) ? ' $text' : '; $text');
    last = text;
  }
  return '$out';
}

Map<K, List<V>> _grouped<K, V>(Iterable<V> items, K Function(V) key) {
  final groups = <K, List<V>>{};
  for (final item in items) {
    groups.putIfAbsent(key(item), () => []).add(item);
  }
  return groups;
}
