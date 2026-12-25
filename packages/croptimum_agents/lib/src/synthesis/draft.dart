import 'package:croptimum_contracts/croptimum_contracts.dart';

/// What a statement in an answer does.
enum ClaimKind {
  /// Reports what a source says.
  fact,

  /// Says how old or how limited a source is. Every cited source has one.
  caveat,

  /// Recommends an action, such as spraying or irrigating. Held to a stricter
  /// age limit.
  advice,

  /// Says that something is missing or could not be established.
  limitation,
}

/// A source a claim relies on, and what the wording tells the reader about its
/// age. The Judge compares these fields, so the check works in every language.
class Citation {
  const Citation({
    required this.evidenceId,
    required this.evidenceVersion,
    required this.shownAs,
    this.shownIssuedAt,
  });

  final String evidenceId;
  final int evidenceVersion;

  /// The freshness the text presents this source as having.
  final Freshness shownAs;

  /// The issue time the text states, or null when it states none.
  final DateTime? shownIssuedAt;

  @override
  bool operator ==(Object other) =>
      other is Citation &&
      other.evidenceId == evidenceId &&
      other.evidenceVersion == evidenceVersion &&
      other.shownAs == shownAs &&
      other.shownIssuedAt == shownIssuedAt;

  @override
  int get hashCode =>
      Object.hash(evidenceId, evidenceVersion, shownAs, shownIssuedAt);
}

/// A number in the answer, tied to the result field and evidence it came from.
///
/// The Judge compares [value] with the source. It never reads numbers out of
/// the text.
class BoundValue {
  const BoundValue({
    required this.taskId,
    required this.field,
    required this.value,
    required this.unit,
    required this.evidenceId,
    required this.evidenceVersion,
  });

  final String taskId;

  /// The field of the task's payload, such as `rainTenthsMm`.
  final String field;

  /// The exact whole-number value, in [unit].
  final int value;
  final String unit;
  final String evidenceId;
  final int evidenceVersion;

  @override
  bool operator ==(Object other) =>
      other is BoundValue &&
      other.taskId == taskId &&
      other.field == field &&
      other.value == value &&
      other.unit == unit &&
      other.evidenceId == evidenceId &&
      other.evidenceVersion == evidenceVersion;

  @override
  int get hashCode =>
      Object.hash(taskId, field, value, unit, evidenceId, evidenceVersion);
}

/// One checkable statement, located in the draft text by UTF-16 offsets.
///
/// The types do not enforce policy. The Judge decides whether a claim is
/// supported well enough, so a faulty draft can be built and caught.
class DraftClaim {
  DraftClaim({
    required this.id,
    required this.kind,
    required this.start,
    required this.end,
    required List<String> taskIds,
    List<Citation> citations = const [],
    List<BoundValue> values = const [],
    this.messageKey,
  }) : taskIds = List.unmodifiable(taskIds),
       citations = List.unmodifiable(citations),
       values = List.unmodifiable(values);

  final String id;
  final ClaimKind kind;
  final int start;
  final int end;
  final List<String> taskIds;
  final List<Citation> citations;
  final List<BoundValue> values;

  /// The catalog message this was worded from, so that a screen can lay out a
  /// dose, a source and a warning differently. The Judge does not use it.
  final String? messageKey;

  @override
  String toString() => 'DraftClaim($id, ${kind.name}, $start-$end)';
}

/// A proposed answer, before the Judge has passed it.
class Draft {
  Draft({
    required this.text,
    required this.language,
    required this.templateVersion,
    required List<DraftClaim> claims,
    this.languageFallback = false,
    this.reviewed = true,
  }) : claims = List.unmodifiable(claims) {
    if (templateVersion.isEmpty) {
      throw ArgumentError.value(templateVersion, 'templateVersion');
    }
  }

  final String text;

  /// The language of [text]: `en`, `si` or `ta`.
  final String language;
  final String templateVersion;

  /// In the order they appear in [text].
  final List<DraftClaim> claims;

  /// True when the requested language had no catalog and English was used.
  final bool languageFallback;

  /// False while the wording of [language] awaits review by a native speaker.
  final bool reviewed;

  String textOf(DraftClaim claim) => text.substring(claim.start, claim.end);
}
