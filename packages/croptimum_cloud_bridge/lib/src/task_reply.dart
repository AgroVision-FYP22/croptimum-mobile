import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'task_failure.dart';

/// Reads a 200 reply into the outcome of [task], or throws [CloudFailure] with
/// `badResult` when it is not an acceptable answer to [sent].
TaskOutcome readTaskReply(
  List<int> body, {
  required TaskInvocation task,
  required Correlation sent,
  required Map<String, ValueCodec> codecs,
  required String implementationVersion,
}) {
  try {
    var json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    final decoders = PayloadDecoders({
      for (final MapEntry(key: name, value: codec) in codecs.entries)
        name: (value, path) => _DecodedPayload(name, codec.decode(value)),
    });
    TaskResult read() => TaskResult.fromJson(json, decoders, fromCloud: true);
    TaskResult result;
    try {
      result = read();
    } catch (_) {
      // A newer or different cloud may send a payload this app cannot read.
      // Its findings are still readable, so keep those.
      final findings = json['findings'];
      if (json['payloadType'] is! String ||
          json['payload'] == null ||
          findings is! List ||
          findings.isEmpty) {
        rethrow;
      }
      json = {...json}
        ..remove('payload')
        ..remove('payloadType');
      result = read();
    }
    if (jsonEncode(result.correlation.toJson()) != jsonEncode(sent.toJson())) {
      throw const CloudFailure(
        TaskFailureCode.badResult,
        'The reply answers another task.',
      );
    }
    return _outcome(result, json['payload'], task, implementationVersion);
  } on CloudFailure {
    rethrow;
  } catch (_) {
    // Codecs cast what they read, so a wrong shape arrives as an Error.
    throw const CloudFailure(
      TaskFailureCode.badResult,
      'The reply could not be read.',
    );
  }
}

TaskOutcome _outcome(
  TaskResult result,
  Object? rawPayload,
  TaskInvocation task,
  String implementationVersion,
) {
  final decoded = result.payload as _DecodedPayload?;
  final forecast = decoded?.value;
  final evidence = [
    for (final e in result.evidence)
      EvidenceReference(
        id: e.id,
        sourceId: e.sourceId,
        sourceVersion: e.sourceVersion,
        kind: e.kind,
        locator: e.locator,
        retrievedAt: e.retrievedAt,
        issuedAt: e.issuedAt,
        validUntil: e.validUntil,
        extract: e.extract,
        freshness: e.freshness,
        taskId: task.correlation.taskId,
        validFrom:
            e.kind == EvidenceKind.forecast && forecast is WeatherForecast
            ? forecast.dayStartUtc
            : null,
      ),
  ];

  final error = result.error;
  if (error != null) {
    final code = TaskFailureCode.values.byName(error.code.name);
    final retryAfterMs = error.retryAfterMs;
    return TaskOutcome(
      correlation: task.correlation,
      status: result.status == TaskStatus.cancelled
          ? TaskResultStatus.cancelled
          : TaskResultStatus.failed,
      reads: task.reads,
      evidence: evidence,
      gaps: result.gaps,
      failure: TaskFailure(
        code: code,
        retryable: error.code.isRetryable,
        retryAfter: retryAfterMs == null
            ? null
            : Duration(milliseconds: retryAfterMs),
        safeDetail: 'The cloud could not do this task.',
      ),
      producedAt: result.producedAt,
      implementationVersion: implementationVersion,
    );
  }

  return TaskOutcome(
    correlation: task.correlation,
    // The wire allows `ok` with gaps; the workflow calls that partial.
    status: result.gaps.isEmpty
        ? TaskResultStatus.succeeded
        : TaskResultStatus.partial,
    payload: decoded == null
        ? null
        : TypedValue(
            type: ValueType(decoded.payloadType),
            value: decoded.value,
          ),
    findings: result.findings,
    reads: task.reads,
    evidence: evidence,
    gaps: result.gaps,
    // Refuses fractions, which the caller reports as a bad result.
    outputDigest: canonicalDigest({
      'payload': decoded == null ? null : rawPayload,
      'findings': [for (final f in result.findings) f.toJson()],
    }),
    producedAt: result.producedAt,
    implementationVersion: implementationVersion,
  );
}

class _DecodedPayload implements TaskPayload {
  _DecodedPayload(this.payloadType, this.value);

  @override
  final String payloadType;
  final Object value;

  /// The bridge only reads results, so this is never written back.
  @override
  Map<String, Object?> toJson() => throw UnsupportedError('read only');
}
