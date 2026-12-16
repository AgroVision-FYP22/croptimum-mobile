import '../common/ids.dart';
import '../evidence/evidence_reference.dart';
import 'json_reader.dart';

/// JSON form of [EvidenceReference]. Absent optional fields are left out.
abstract final class EvidenceReferenceCodec {
  static Map<String, Object?> toJson(EvidenceReference evidence) => {
    'id': evidence.id,
    'version': evidence.version,
    'taskId': evidence.taskId.value,
    'sourceId': evidence.sourceId,
    'sourceVersion': evidence.sourceVersion,
    'kind': evidence.kind.name,
    'locator': evidence.locator,
    'sha256': evidence.sha256.value,
    'retrievedAt': evidence.retrievedAt.toString(),
    'issuedAt': ?evidence.issuedAt?.toString(),
    'validFrom': ?evidence.validFrom?.toString(),
    'validUntil': ?evidence.validUntil?.toString(),
    'region': ?evidence.region,
    'unit': ?evidence.unit,
    'extract': ?evidence.extract,
  };

  static EvidenceReference read(JsonReader r) => EvidenceReference(
    id: r.string('id'),
    version: r.integer('version'),
    taskId: r.parsed('taskId', TaskId.parse),
    sourceId: r.string('sourceId'),
    sourceVersion: r.string('sourceVersion'),
    kind: r.choice('kind', EvidenceKind.values.asNameMap()),
    locator: r.string('locator'),
    sha256: r.parsed('sha256', Sha256.parse),
    retrievedAt: r.instant('retrievedAt'),
    issuedAt: r.optional('issuedAt', r.instant),
    validFrom: r.optional('validFrom', r.instant),
    validUntil: r.optional('validUntil', r.instant),
    region: r.optional('region', r.string),
    unit: r.optional('unit', r.string),
    extract: r.optional('extract', r.string),
  );
}
