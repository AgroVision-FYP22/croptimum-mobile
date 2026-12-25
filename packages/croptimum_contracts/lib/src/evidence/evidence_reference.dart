import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// What sort of source a piece of evidence comes from.
enum EvidenceKind {
  /// A written source.
  document('document'),

  /// A measured or observed reading.
  observation('observation'),

  /// A prediction.
  forecast('forecast'),

  /// Output of a model.
  model('model'),

  /// Something the user stated.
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
  /// Still applies.
  current('current'),

  /// From a past snapshot that may have changed.
  dated('dated'),

  /// Past its validity window.
  expired('expired'),

  /// Age or validity cannot be told.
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
  /// Creates a validated provenance record.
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
    this.version = 1,
    this.taskId,
    this.sha256,
    this.validFrom,
    this.region,
    this.unit,
    this.uncertainty,
  }) {
    checkString(id, 'id');
    checkString(sourceId, 'sourceId');
    checkString(sourceVersion, 'sourceVersion');
    checkString(locator, 'locator');
    checkTimestamp(retrievedAt, 'retrievedAt');
    checkAtLeast(version, 1, 'version');
    if (issuedAt case final value?) checkTimestamp(value, 'issuedAt');
    if (validFrom case final value?) checkTimestamp(value, 'validFrom');
    if (validUntil case final value?) checkTimestamp(value, 'validUntil');
    if (extract case final value?) {
      checkString(value, 'extract', maxLength: maxExtractLength);
    }
  }

  /// Decodes a reference found at [path].
  ///
  /// With [fromCloud], unknown fields are ignored.
  static EvidenceReference fromJson(
    Object? json, [
    String path = r'$',
    bool fromCloud = false,
  ]) {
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
    if (!fromCloud) r.done();
    return value;
  }

  /// Longest supporting extract.
  static const int maxExtractLength = 512;

  /// Cited by claims in the same result.
  final String id;

  /// Identifies the source.
  final String sourceId;

  /// Version of the source used.
  final String sourceVersion;

  /// Sort of source.
  final EvidenceKind kind;

  /// Page, section or record key within the source.
  final String locator;

  /// When the source was fetched, in UTC.
  final DateTime retrievedAt;

  /// When the source published or observed it.
  final DateTime? issuedAt;

  /// When it stops applying.
  final DateTime? validUntil;

  /// Short supporting passage.
  final String? extract;

  /// Whether it still applies.
  final Freshness freshness;

  /// Workflow-local citation version. A wire reference starts at version one.
  final int version;

  /// Producing task and source digest recorded by the local workflow.
  final String? taskId;
  final String? sha256;

  /// Workflow metadata used when rendering and judging advice.
  final DateTime? validFrom;
  final String? region;
  final String? unit;
  final String? uncertainty;

  /// Worker wire JSON. The Blackboard journal also stores workflow metadata.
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
