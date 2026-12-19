import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// A factual statement and the evidence that supports it.
final class Claim {
  /// Creates a claim that cites distinct evidence.
  Claim({
    required this.id,
    required this.text,
    required List<String> evidenceIds,
  }) : evidenceIds = List.unmodifiable(evidenceIds) {
    checkString(id, 'id');
    checkString(text, 'text', maxLength: maxTextLength);
    checkSize(
      this.evidenceIds.length,
      'evidenceIds',
      min: 1,
      max: maxEvidenceIds,
    );
    if (_repeats(this.evidenceIds)) {
      throw ArgumentError('evidenceIds must not repeat');
    }
    for (final evidenceId in this.evidenceIds) {
      checkString(evidenceId, 'evidenceIds entry');
    }
  }

  /// Decodes a claim found at [path].
  static Claim fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final id = r.requireString('id');
    final text = r.requireString('text', maxLength: maxTextLength);
    final evidenceIds = r.requireList(
      'evidenceIds',
      JsonReader.asString,
      minItems: 1,
      maxItems: maxEvidenceIds,
    );
    if (_repeats(evidenceIds)) r.fail('evidenceIds', 'duplicate id');
    r.done();
    return Claim(id: id, text: text, evidenceIds: evidenceIds);
  }

  static bool _repeats(List<String> ids) => ids.toSet().length != ids.length;

  /// Longest claim text.
  static const int maxTextLength = 512;

  /// Most evidence one claim may cite.
  static const int maxEvidenceIds = 8;

  /// Identifies the claim within its result.
  final String id;

  /// The statement itself.
  final String text;

  /// IDs of [Claim]'s supporting evidence in the same result.
  final List<String> evidenceIds;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'evidenceIds': evidenceIds,
  };
}

/// A payload with claims, which a result checks against its evidence.
abstract interface class HasClaims {
  /// Every claim the payload makes.
  List<Claim> get claims;
}
