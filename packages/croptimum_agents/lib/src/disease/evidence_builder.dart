import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'excerpt.dart';

/// Turns pack passages and distinctions into claims and the evidence they cite.
///
/// Evidence IDs are `e1`, `e2`… and claim IDs `c1`, `c2`… in the order added,
/// so one builder serves one result. Reference guidance is dated: its
/// retrieval time is the source snapshot date, never the time of the request.
final class EvidenceBuilder {
  /// Creates a builder that cites [pack] as the source version.
  EvidenceBuilder(this._pack);

  final PackInfo _pack;
  final List<EvidenceReference> _evidence = [];
  int _claimCount = 0;

  /// The evidence added so far, in order.
  List<EvidenceReference> get evidence => List.unmodifiable(_evidence);

  /// Adds [passage] as document evidence and returns the claim that cites it.
  Claim addPassage(Passage passage) =>
      _add(passage.source, passage.passageId, passage.body);

  /// Adds [distinction] as document evidence and returns the claim that cites
  /// it. Its locator is `distinction:<subjectA>:<subjectB>`.
  Claim addDistinction(Distinction distinction) => _add(
    distinction.source,
    'distinction:${distinction.subjectA}:${distinction.subjectB}',
    distinction.text,
  );

  Claim _add(Source source, String locator, String text) {
    final cut = excerpt(text);
    if (cut.isEmpty) throw ArgumentError('text must not be blank');
    final evidenceId = 'e${_evidence.length + 1}';
    _evidence.add(
      EvidenceReference(
        id: evidenceId,
        sourceId: source.sourceId,
        sourceVersion: _pack.kbVersion,
        kind: EvidenceKind.document,
        locator: locator,
        retrievedAt: source.retrievedAt,
        extract: cut,
        freshness: Freshness.dated,
      ),
    );
    _claimCount += 1;
    return Claim(id: 'c$_claimCount', text: cut, evidenceIds: [evidenceId]);
  }
}
