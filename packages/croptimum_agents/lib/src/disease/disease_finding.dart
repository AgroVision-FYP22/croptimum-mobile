import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../safety/verbatim_payload.dart';

/// Value type and operations of the disease agent in the workflow.
const diseaseFindingValueType = ValueType('DiseaseFinding');
const diseaseIdentifyOperation = OperationId('disease.identify');
const diseaseLookupOperation = OperationId('disease.lookup');

/// What a disease operation found.
enum DiseaseOutcome {
  /// The photo supports one disease.
  identified,

  /// The photo supports several and does not decide.
  possibilities,

  /// The photo looks most like a healthy leaf.
  healthy,

  /// The photo looks most like damage by a pest.
  pestSuspected,

  /// The photo matches nothing the check knows well enough.
  noMatch,

  /// The photo cannot be used.
  photoUnusable,

  /// The model that reads photos is not installed.
  photoNotChecked,

  /// The question named one disease.
  guidance,

  /// The question named, or could mean, several diseases.
  severalNames,

  /// The question named no disease the guide lists.
  nameNotFound,

  /// The guide or the photo check does not cover the crop.
  cropNotCovered,
}

/// A disease, pest or healthy class, as the pack names it.
final class DiseaseName {
  const DiseaseName({required this.subjectId, required this.name, this.score});

  final String subjectId;
  final String name;

  /// The classifier's score for a photo. It ranks the candidates and is not a
  /// probability until calibration is measured, so it is stored for evaluation
  /// and never shown.
  final double? score;
}

/// Text copied from the knowledge pack, with where it came from.
final class DiseaseText {
  const DiseaseText({
    required this.evidenceId,
    required this.text,
    required this.sourceTitle,
    required this.sourceDate,
    this.section,
  });

  final String evidenceId;
  final String text;
  final String sourceTitle;

  /// The day the source was copied, as `YYYY-MM-DD`.
  final String sourceDate;

  /// Null for the difference between two diseases.
  final GuidanceSection? section;

  Map<String, Object?> _toCanonical() => {
    'evidenceId': evidenceId,
    'text': text,
    'sourceTitle': sourceTitle,
    'sourceDate': sourceDate,
    'section': ?section?.wireName,
  };

  static DiseaseText _fromCanonical(Map<String, Object?> json) {
    final section = json['section'] as String?;
    return DiseaseText(
      evidenceId: json['evidenceId'] as String,
      text: json['text'] as String,
      sourceTitle: json['sourceTitle'] as String,
      sourceDate: json['sourceDate'] as String,
      section: section == null
          ? null
          : GuidanceSection.fromWire(section, 'section'),
    );
  }
}

/// Products of an official spray table, as the answer shows them.
final class DiseaseTreatments {
  DiseaseTreatments({
    required this.evidenceId,
    required List<String> lines,
    required this.total,
    required this.sourceTitle,
    required this.sourceDate,
    this.note,
    this.forVector = false,
  }) : lines = List.unmodifiable(lines);

  final String evidenceId;

  /// One line for each product shown, with amounts copied from the table.
  final List<String> lines;

  /// How many products the table lists.
  final int total;

  /// The book's note on use, which holds limits.
  final String? note;

  /// Whether the products act on the insect that spreads a virus.
  final bool forVector;
  final String sourceTitle;

  /// The day the source was copied, as `YYYY-MM-DD`.
  final String sourceDate;

  Map<String, Object?> _toCanonical() => {
    'evidenceId': evidenceId,
    'lines': lines,
    'total': total,
    'note': ?note,
    'forVector': forVector,
    'sourceTitle': sourceTitle,
    'sourceDate': sourceDate,
  };

  static DiseaseTreatments _fromCanonical(Map<String, Object?> json) =>
      DiseaseTreatments(
        evidenceId: json['evidenceId'] as String,
        lines: (json['lines'] as List).cast<String>(),
        total: json['total'] as int,
        note: json['note'] as String?,
        forVector: json['forVector'] as bool,
        sourceTitle: json['sourceTitle'] as String,
        sourceDate: json['sourceDate'] as String,
      );
}

/// The result of a disease operation, in the shape the workflow stores.
final class DiseaseFinding implements VerbatimPayload {
  DiseaseFinding({
    required this.outcome,
    required this.crop,
    List<DiseaseName> names = const [],
    List<DiseaseText> passages = const [],
    this.difference,
    this.treatments,
  }) : names = List.unmodifiable(names),
       passages = List.unmodifiable(passages);

  final DiseaseOutcome outcome;

  /// The crop as the turn named it.
  final String crop;

  /// For a photo, the candidates, best first. For a question, the diseases it
  /// names or could mean.
  final List<DiseaseName> names;

  final List<DiseaseText> passages;

  /// How the two leading candidates of an undecided photo differ.
  final DiseaseText? difference;

  /// Set only when the question asked for a treatment and the disease is clear.
  final DiseaseTreatments? treatments;

  @override
  List<String> get verbatimLines => [...?treatments?.lines, ?treatments?.note];

  /// A form made only of text: stable to hash and store.
  Map<String, Object?> toCanonical() => {
    'outcome': outcome.name,
    'crop': crop,
    'names': [
      for (final n in names)
        {
          'subjectId': n.subjectId,
          'name': n.name,
          // Text keeps every digit of the double.
          'score': ?n.score?.toString(),
        },
    ],
    'passages': [for (final p in passages) p._toCanonical()],
    'difference': ?difference?._toCanonical(),
    'treatments': ?treatments?._toCanonical(),
  };

  static DiseaseFinding fromCanonical(Map<String, Object?> json) {
    final difference = json['difference'] as Map?;
    return DiseaseFinding(
      outcome: DiseaseOutcome.values.byName(json['outcome'] as String),
      crop: json['crop'] as String,
      names: [
        for (final n in (json['names'] as List).cast<Map>())
          DiseaseName(
            subjectId: n['subjectId'] as String,
            name: n['name'] as String,
            score: switch (n['score']) {
              final String score => double.parse(score),
              _ => null,
            },
          ),
      ],
      passages: [
        for (final p in (json['passages'] as List).cast<Map>())
          DiseaseText._fromCanonical(p.cast<String, Object?>()),
      ],
      difference: difference == null
          ? null
          : DiseaseText._fromCanonical(difference.cast<String, Object?>()),
      treatments: switch (json['treatments']) {
        final Map<Object?, Object?> stored => DiseaseTreatments._fromCanonical(
          stored.cast<String, Object?>(),
        ),
        _ => null,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DiseaseFinding &&
      canonicalJson(other.toCanonical()) == canonicalJson(toCanonical());

  @override
  int get hashCode => canonicalJson(toCanonical()).hashCode;
}

/// Stores a [DiseaseFinding] in the durable Blackboard.
final class DiseaseFindingCodec implements ValueCodec {
  const DiseaseFindingCodec();

  @override
  ValueType get type => diseaseFindingValueType;

  @override
  Object? encode(Object value) {
    if (value is! DiseaseFinding) {
      throw ArgumentError('Expected a DiseaseFinding.');
    }
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) =>
      DiseaseFinding.fromCanonical((json as Map).cast<String, Object?>());
}
