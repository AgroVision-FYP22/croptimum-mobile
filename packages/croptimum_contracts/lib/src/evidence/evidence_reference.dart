import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// What sort of source a piece of evidence comes from.
enum EvidenceKind {
  document('document'),
  observation('observation'),
  forecast('forecast'),
  model('model'),
  user('user');

  const EvidenceKind(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static EvidenceKind fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// Whether evidence still applies.
enum Freshness {
  current('current'),
  dated('dated'),
  expired('expired'),
  unknown('unknown');

  const Freshness(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static Freshness fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// Provenance of one supporting source.
final class EvidenceReference {
  EvidenceReference({
    required this.id,
    required this.sourceId,
    required this.sourceVersion,
    required this.kind,
    required this.locator,
    required this.retrievedAt,
    this.issuedAt,
    this.validUntil,
    this.extract,
    required this.freshness,
  }) {
    checkString(id, 'id');
    checkString(sourceId, 'sourceId');
    checkString(sourceVersion, 'sourceVersion');
    checkString(locator, 'locator');
    checkTimestamp(retrievedAt, 'retrievedAt');
    if (issuedAt case final value?) checkTimestamp(value, 'issuedAt');
    if (validUntil case final value?) checkTimestamp(value, 'validUntil');
    if (extract case final value?) {
      checkString(value, 'extract', maxLength: maxExtractLength);
    }
  }

  /// Decodes a reference found at [path].
  static EvidenceReference fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = EvidenceReference(
      id: r.requireString('id'),
      sourceId: r.requireString('sourceId'),
      sourceVersion: r.requireString('sourceVersion'),
      kind: r.requireEnum('kind', EvidenceKind.fromWire),
      locator: r.requireString('locator'),
      retrievedAt: r.requireTimestamp('retrievedAt'),
      issuedAt: r.optionalTimestamp('issuedAt'),
      validUntil: r.optionalTimestamp('validUntil'),
      extract: r.optionalString('extract', maxLength: maxExtractLength),
      freshness: r.requireEnum('freshness', Freshness.fromWire),
    );
    r.done();
    return value;
  }

  /// Longest supporting extract.
  static const int maxExtractLength = 512;

  final String id;
  final String sourceId;
  final String sourceVersion;
  final EvidenceKind kind;

  /// Page, section or record key within the source.
  final String locator;
  final DateTime retrievedAt;
  final DateTime? issuedAt;
  final DateTime? validUntil;
  final String? extract;
  final Freshness freshness;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'sourceVersion': sourceVersion,
    'kind': kind.wireName,
    'locator': locator,
    'retrievedAt': JsonWrite.toUtcIso(retrievedAt),
    if (issuedAt case final value?) 'issuedAt': JsonWrite.toUtcIso(value),
    if (validUntil case final value?) 'validUntil': JsonWrite.toUtcIso(value),
    'extract': ?extract,
    'freshness': freshness.wireName,
  };
}
