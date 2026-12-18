import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Value types of the pest operations.
const photoValueType = ValueType('Photo');
const questionValueType = ValueType('Question');
const pestNameValueType = ValueType('PestName');
const pestFindingValueType = ValueType('PestFinding');

const pestIdentifyOperation = OperationId('pest.identify');
const pestLookupOperation = OperationId('pest.lookup');

/// Gap reasons, so wording and Judge rules can match on them.
const gapPestUncertain = 'pest_uncertain';
const gapPestNoCloseMatch = 'pest_no_close_match';
const gapPestEvidenceMissing = 'pest_evidence_missing';
const gapPestUnavailable = 'pest_unavailable';

/// What a pest operation found, in the shape the workflow stores.
///
/// It wraps the agent's own [PestResult]. The names `pestName`, `candidates`
/// and `isUncertain` follow the cloud's pest payload, so a cloud result can be
/// mapped to this one later. Scores are uncalibrated classifier rankings, never
/// probabilities.
class PestFinding {
  const PestFinding(this.result);

  final PestResult result;

  PestStatus get status => result.status;
  List<PestCandidate> get candidates => result.candidates;
  PestEvidence? get evidence => result.evidence;
  PestEvidenceGap? get evidenceGap => result.evidenceGap;

  /// The pest the photo or the name supports, if any.
  String? get pestName => switch (status) {
    PestStatus.identified => candidates.firstOrNull?.label,
    PestStatus.guidance => evidence?.label,
    _ => null,
  };

  /// The candidate a supported photo identification names.
  PestCandidate? get lead =>
      status == PestStatus.identified ? candidates.firstOrNull : null;

  bool get isUncertain =>
      status == PestStatus.uncertain || status == PestStatus.noCloseMatch;

  /// A form made only of text, integers and booleans: stable to hash and store.
  Map<String, Object?> toCanonical() => {
    'status': status.name,
    'candidates': [
      for (final c in candidates)
        {
          'id': c.id,
          'label': c.label,
          'groupOnly': c.groupOnly,
          // Text keeps every digit of the double.
          'score': c.score.toString(),
        },
    ],
    'evidence': ?_evidence(evidence),
    'evidenceGap': ?evidenceGap?.name,
  };

  static Map<String, Object?>? _evidence(PestEvidence? e) => e == null
      ? null
      : {
          'classId': e.classId,
          'label': e.label,
          'document': e.document,
          'packVersion': e.packVersion,
          'retrievedAtMs': e.retrievedAt.millisecondsSinceEpoch,
          'passages': [
            for (final p in e.passages)
              {'id': p.id, 'section': p.section, 'text': p.text},
          ],
        };

  static PestFinding fromCanonical(Map<String, Object?> json) {
    final evidence = json['evidence'] as Map<String, Object?>?;
    final gap = json['evidenceGap'] as String?;
    return PestFinding(
      PestResult(
        status: PestStatus.values.byName(json['status'] as String),
        candidates: [
          for (final c in json['candidates'] as List)
            PestCandidate(
              id: (c as Map)['id'] as int,
              label: c['label'] as String,
              groupOnly: c['groupOnly'] as bool,
              score: double.parse(c['score'] as String),
            ),
        ],
        evidence: evidence == null
            ? null
            : PestEvidence(
                classId: evidence['classId'] as int,
                label: evidence['label'] as String,
                document: evidence['document'] as String,
                packVersion: evidence['packVersion'] as String,
                retrievedAt: DateTime.fromMillisecondsSinceEpoch(
                  evidence['retrievedAtMs'] as int,
                  isUtc: true,
                ),
                passages: [
                  for (final p in evidence['passages'] as List)
                    PestPassage(
                      id: (p as Map)['id'] as int,
                      section: p['section'] as String,
                      text: p['text'] as String,
                    ),
                ],
              ),
        evidenceGap: gap == null ? null : PestEvidenceGap.values.byName(gap),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PestFinding &&
      jsonEncode(other.toCanonical()) == jsonEncode(toCanonical());

  @override
  int get hashCode => jsonEncode(toCanonical()).hashCode;
}

/// Stores a [PestFinding] in the durable Blackboard.
class PestFindingCodec implements ValueCodec {
  const PestFindingCodec();

  @override
  ValueType get type => pestFindingValueType;

  @override
  Object? encode(Object value) {
    if (value is! PestFinding) throw ArgumentError('Expected a PestFinding.');
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) =>
      PestFinding.fromCanonical((json as Map).cast<String, Object?>());
}
