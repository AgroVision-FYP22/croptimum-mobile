import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// One fact that a cloud worker found, in the same shape for every agent.
///
/// [kind], [importance] and [safety] stay text, because the cloud may add
/// values. An unknown one is read the careful way: as essential, and as a dose.
final class Finding {
  /// Creates a finding that cites 1 to 8 distinct sources.
  Finding({
    required this.id,
    required this.kind,
    this.importance = 'essential',
    this.safety = 'none',
    required this.subject,
    required this.text,
    this.condition,
    List<FindingValue> values = const [],
    required List<String> evidenceIds,
  }) : values = List.unmodifiable(values),
       evidenceIds = List.unmodifiable(evidenceIds) {
    checkString(id, 'id');
    checkString(kind, 'kind');
    checkString(importance, 'importance');
    checkString(safety, 'safety');
    checkString(subject, 'subject');
    checkString(text, 'text', maxLength: maxTextLength);
    if (condition case final value?) {
      checkString(value, 'condition', maxLength: maxTextLength);
    }
    checkSize(this.values.length, 'values');
    checkSize(this.evidenceIds.length, 'evidenceIds', min: 1, max: maxSources);
    if (this.evidenceIds.toSet().length != this.evidenceIds.length) {
      throw ArgumentError('evidenceIds must not repeat');
    }
  }

  /// Decodes a finding found at [path]. Fields this app does not know are
  /// ignored, so that a newer cloud does not break an installed app.
  static Finding fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final evidenceIds = r.requireList(
      'evidenceIds',
      JsonReader.asString,
      minItems: 1,
      maxItems: maxSources,
    );
    if (evidenceIds.toSet().length != evidenceIds.length) {
      r.fail('evidenceIds', 'duplicate id');
    }
    return Finding(
      id: r.requireString('id'),
      kind: r.requireString('kind'),
      importance: r.requireString('importance'),
      safety: r.requireString('safety'),
      subject: r.requireString('subject'),
      text: r.requireString('text', maxLength: maxTextLength),
      condition: r.optionalString('condition', maxLength: maxTextLength),
      values: r.optionalValue('values') == null
          ? const []
          : r.requireList('values', FindingValue.fromJson),
      evidenceIds: evidenceIds,
    );
  }

  /// Longest text or condition.
  static const int maxTextLength = 512;

  /// Most sources of one finding.
  static const int maxSources = 8;

  final String id;

  /// A label such as `control`. Values never seen before are allowed.
  final String kind;
  final String importance;
  final String safety;

  /// What the finding is about, such as a pest or a crop.
  final String subject;

  /// Stands on its own and is shown as it is.
  final String text;

  /// When [text] holds, such as "Only if the pest is aphids".
  final String? condition;

  /// The figures of [text] again, by name.
  final List<FindingValue> values;
  final List<String> evidenceIds;

  /// Whether this is an amount to apply, or a remark that belongs to one.
  bool get isDose => safety != 'none';

  /// Whether it may not be dropped for space before a detail is.
  bool get isEssential => importance != 'detail';

  /// [text] with its [condition], which is never left out.
  String get line => condition == null ? text : '$condition: $text';

  /// JSON form, equal to what was received apart from unknown fields.
  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'importance': importance,
    'safety': safety,
    'subject': subject,
    'text': text,
    'condition': ?condition,
    'values': [for (final value in values) value.toJson()],
    'evidenceIds': evidenceIds,
  };
}

/// One figure of a finding, written as its source writes it.
final class FindingValue {
  FindingValue({required this.name, required this.value}) {
    checkString(name, 'name');
    checkString(value, 'value', maxLength: Finding.maxTextLength);
  }

  /// Decodes a value found at [path], ignoring unknown fields.
  static FindingValue fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    return FindingValue(
      name: r.requireString('name'),
      value: r.requireString('value', maxLength: Finding.maxTextLength),
    );
  }

  final String name;
  final String value;

  Map<String, Object?> toJson() => {'name': name, 'value': value};
}

/// Why [findings] do not fit [evidenceIds], or null when they do.
RuleViolation? findingsViolation(
  List<Finding> findings,
  Set<String> evidenceIds,
) {
  final ids = <String>{};
  for (final (index, finding) in findings.indexed) {
    if (!ids.add(finding.id)) {
      return (field: 'findings[$index].id', message: 'duplicate id');
    }
    if (!evidenceIds.containsAll(finding.evidenceIds)) {
      return (field: 'findings[$index]', message: 'cites unknown evidence');
    }
  }
  return null;
}
