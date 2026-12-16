import '../common/ids.dart';
import '../common/instant.dart';

/// What sort of source a piece of evidence is.
enum EvidenceKind { document, observation, forecast, model, user }

/// An immutable pointer to the source behind a fact.
///
/// Freshness is deliberately not a field: it depends on the current time, so
/// ask `FreshnessPolicy` when the evidence is used.
final class EvidenceReference {
  /// Throws [FormatException] for an empty text field, a version below 1, an
  /// over-long extract or a validity window that ends before it starts.
  EvidenceReference({
    required this.id,
    required this.version,
    required this.taskId,
    required this.sourceId,
    required this.sourceVersion,
    required this.kind,
    required this.locator,
    required this.sha256,
    required this.retrievedAt,
    this.issuedAt,
    this.validFrom,
    this.validUntil,
    this.region,
    this.unit,
    this.extract,
  }) {
    final texts = {
      'id': id,
      'sourceId': sourceId,
      'sourceVersion': sourceVersion,
      'locator': locator,
      'region': region,
      'unit': unit,
      'extract': extract,
    };
    for (final MapEntry(:key, :value) in texts.entries) {
      if (value != null && value.isEmpty) {
        throw FormatException('$key must not be empty');
      }
    }
    if (version < 1) throw const FormatException('version must be at least 1');
    if ((extract?.runes.length ?? 0) > maxExtractLength) {
      throw const FormatException('extract is too long');
    }
    if (validFrom != null &&
        validUntil != null &&
        validUntil!.isBefore(validFrom!)) {
      throw const FormatException('validUntil is before validFrom');
    }
  }

  static const int maxExtractLength = 512;

  /// Unique within one turn revision.
  final String id;
  final int version;

  /// The task that obtained it.
  final TaskId taskId;
  final String sourceId;
  final String sourceVersion;
  final EvidenceKind kind;

  /// Where in the source: a page, section or record key.
  final String locator;

  /// Digest of the source content.
  final Sha256 sha256;

  /// When Croptimum fetched it. Never a substitute for [issuedAt].
  final Instant retrievedAt;

  /// When the source published or observed it; null if the source did not say.
  final Instant? issuedAt;
  final Instant? validFrom;

  /// End of the validity window, or the review date of a document.
  final Instant? validUntil;
  final String? region;
  final String? unit;

  /// A short supporting quotation.
  final String? extract;

  @override
  bool operator ==(Object other) =>
      other is EvidenceReference &&
      other.id == id &&
      other.version == version &&
      other.taskId == taskId &&
      other.sourceId == sourceId &&
      other.sourceVersion == sourceVersion &&
      other.kind == kind &&
      other.locator == locator &&
      other.sha256 == sha256 &&
      other.retrievedAt == retrievedAt &&
      other.issuedAt == issuedAt &&
      other.validFrom == validFrom &&
      other.validUntil == validUntil &&
      other.region == region &&
      other.unit == unit &&
      other.extract == extract;

  @override
  int get hashCode => Object.hash(
    id,
    version,
    taskId,
    sourceId,
    sourceVersion,
    kind,
    locator,
    sha256,
    retrievedAt,
    issuedAt,
    validFrom,
    validUntil,
    region,
    unit,
    extract,
  );

  @override
  String toString() => 'EvidenceReference($id@$version, ${kind.name})';
}
