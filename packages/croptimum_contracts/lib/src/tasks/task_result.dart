import '../evidence/claim.dart';
import '../evidence/evidence_reference.dart';
import '../evidence/finding.dart';
import '../json/decode_exception.dart';
import '../json/field_rules.dart';
import '../json/json_reader.dart';
import 'correlation.dart';
import 'task_error.dart';
import 'task_payload.dart';
import 'task_status.dart';

/// The outcome of one task attempt.
final class TaskResult {
  /// A complete result with a payload, [findings] or both.
  TaskResult.ok({
    required Correlation correlation,
    TaskPayload? payload,
    List<Finding> findings = const [],
    List<EvidenceReference> evidence = const [],
    List<String> gaps = const [],
    required DateTime producedAt,
    required String implementationVersion,
  }) : this._(
         correlation: correlation,
         status: TaskStatus.ok,
         payload: payload,
         findings: findings,
         evidence: evidence,
         gaps: gaps,
         producedAt: producedAt,
         implementationVersion: implementationVersion,
       );

  /// A usable payload that leaves the listed [gaps].
  TaskResult.partial({
    required Correlation correlation,
    TaskPayload? payload,
    List<Finding> findings = const [],
    List<EvidenceReference> evidence = const [],
    required List<String> gaps,
    required DateTime producedAt,
    required String implementationVersion,
  }) : this._(
         correlation: correlation,
         status: TaskStatus.partial,
         payload: payload,
         findings: findings,
         evidence: evidence,
         gaps: gaps,
         producedAt: producedAt,
         implementationVersion: implementationVersion,
       );

  /// An attempt that produced no payload.
  TaskResult.failed({
    required Correlation correlation,
    required TaskError error,
    List<EvidenceReference> evidence = const [],
    List<String> gaps = const [],
    required DateTime producedAt,
    required String implementationVersion,
  }) : this._(
         correlation: correlation,
         status: TaskStatus.failed,
         error: error,
         evidence: evidence,
         gaps: gaps,
         producedAt: producedAt,
         implementationVersion: implementationVersion,
       );

  /// [error] defaults to the `cancelled` code, the only one allowed.
  TaskResult.cancelled({
    required Correlation correlation,
    TaskError? error,
    List<EvidenceReference> evidence = const [],
    List<String> gaps = const [],
    required DateTime producedAt,
    required String implementationVersion,
  }) : this._(
         correlation: correlation,
         status: TaskStatus.cancelled,
         error: error ?? TaskError(TaskErrorCode.cancelled),
         evidence: evidence,
         gaps: gaps,
         producedAt: producedAt,
         implementationVersion: implementationVersion,
       );

  TaskResult._({
    required this.correlation,
    required this.status,
    this.payload,
    List<Finding> findings = const [],
    required List<EvidenceReference> evidence,
    required List<String> gaps,
    this.error,
    required this.producedAt,
    required this.implementationVersion,
  }) : findings = List.unmodifiable(findings),
       evidence = List.unmodifiable(evidence),
       gaps = List.unmodifiable(gaps) {
    checkSize(this.findings.length, 'findings');
    checkSize(this.evidence.length, 'evidence');
    checkSize(this.gaps.length, 'gaps');
    for (final gap in this.gaps) {
      checkString(gap, 'gaps entry', pattern: gapPattern);
    }
    checkTimestamp(producedAt, 'producedAt');
    checkString(implementationVersion, 'implementationVersion');
    final violation = _violation(
      status,
      payload,
      this.findings,
      this.evidence,
      gaps,
      error,
    );
    if (violation != null) {
      throw ArgumentError('${violation.field}: ${violation.message}');
    }
  }

  /// Decodes a result found at [path].
  ///
  /// With [fromCloud], fields this app does not know are ignored, so that a
  /// newer cloud does not break an installed app.
  static TaskResult fromJson(
    Object? json,
    PayloadDecoders decoders, {
    String path = r'$',
    bool fromCloud = false,
  }) {
    final r = JsonReader(json, path);
    final correlation = Correlation.fromJson(
      r.requireValue('correlation'),
      r.pathOf('correlation'),
    );
    final status = r.requireEnum('status', TaskStatus.fromWire);
    final payloadType = r.optionalString('payloadType');
    final payloadJson = r.optionalValue('payload');
    if (payloadType == null && payloadJson != null) {
      r.fail('payloadType', 'required with a payload');
    }
    if (payloadType != null && payloadJson == null) {
      r.fail('payload', 'required with a payloadType');
    }
    final payload = payloadType == null
        ? null
        : decoders.decode(
            payloadType,
            payloadJson,
            typePath: r.pathOf('payloadType'),
            payloadPath: r.pathOf('payload'),
          );
    final findings = r.optionalValue('findings') == null
        ? const <Finding>[]
        : r.requireList('findings', Finding.fromJson);
    final evidence = r.requireList(
      'evidence',
      (item, path) => EvidenceReference.fromJson(item, path, fromCloud),
    );
    final gaps = r.requireList(
      'gaps',
      (item, path) => JsonReader.asString(item, path, pattern: gapPattern),
    );
    final errorJson = r.optionalValue('error');
    final error = errorJson == null
        ? null
        : TaskError.fromJson(errorJson, r.pathOf('error'));
    final producedAt = r.requireTimestamp('producedAt');
    final implementationVersion = r.requireString('implementationVersion');
    if (!fromCloud) r.done();

    final violation = _violation(
      status,
      payload,
      findings,
      evidence,
      gaps,
      error,
    );
    if (violation != null) {
      throw DecodeException(r.pathOf(violation.field), violation.message);
    }
    return TaskResult._(
      correlation: correlation,
      status: status,
      payload: payload,
      findings: findings,
      evidence: evidence,
      gaps: gaps,
      error: error,
      producedAt: producedAt,
      implementationVersion: implementationVersion,
    );
  }

  static RuleViolation? _violation(
    TaskStatus status,
    TaskPayload? payload,
    List<Finding> findings,
    List<EvidenceReference> evidence,
    List<String> gaps,
    TaskError? error,
  ) {
    final succeeded = status == TaskStatus.ok || status == TaskStatus.partial;
    if (succeeded) {
      if (payload == null && findings.isEmpty) {
        return (field: 'payload', message: 'required for this status');
      }
      if (error != null) {
        return (field: 'error', message: 'not allowed for this status');
      }
      if (status == TaskStatus.partial && gaps.isEmpty) {
        return (field: 'gaps', message: 'partial needs at least one gap');
      }
    } else {
      if (payload != null) {
        return (field: 'payload', message: 'not allowed for this status');
      }
      if (findings.isNotEmpty) {
        return (field: 'findings', message: 'not allowed for this status');
      }
      if (error == null) {
        return (field: 'error', message: 'required for this status');
      }
      final cancelledCode = error.code == TaskErrorCode.cancelled;
      if (cancelledCode != (status == TaskStatus.cancelled)) {
        return (field: 'error.code', message: 'does not match the status');
      }
    }

    final ids = <String>{};
    for (final (index, reference) in evidence.indexed) {
      if (!ids.add(reference.id)) {
        return (field: 'evidence[$index].id', message: 'duplicate id');
      }
    }
    if (payload case final HasClaims claimed) {
      for (final claim in claimed.claims) {
        if (!ids.containsAll(claim.evidenceIds)) {
          return (field: 'payload', message: 'a claim cites unknown evidence');
        }
      }
    }
    return findingsViolation(findings, ids);
  }

  /// The request this answers.
  final Correlation correlation;

  /// How the attempt ended.
  final TaskStatus status;

  /// Present only for ok and partial, and not always then: a cloud result may
  /// hold [findings] alone.
  final TaskPayload? payload;

  /// Everything a cloud worker found. Local workers leave it empty.
  final List<Finding> findings;

  /// Sources the claims cite.
  final List<EvidenceReference> evidence;

  /// Stable codes for what is missing.
  final List<String> gaps;

  /// Present only for failed and cancelled.
  final TaskError? error;

  /// When the result was made, in UTC.
  final DateTime producedAt;

  /// Version of the worker that made it.
  final String implementationVersion;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'correlation': correlation.toJson(),
    'status': status.wireName,
    'payloadType': ?payload?.payloadType,
    'payload': ?payload?.toJson(),
    if (findings.isNotEmpty)
      'findings': [for (final finding in findings) finding.toJson()],
    'evidence': [for (final reference in evidence) reference.toJson()],
    'gaps': gaps,
    'error': ?error?.toJson(),
    'producedAt': JsonWrite.toUtcIso(producedAt),
    'implementationVersion': implementationVersion,
  };
}
