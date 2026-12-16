import '../common/ids.dart';
import '../common/language.dart';
import '../evidence/evidence_reference.dart';
import '../tasks/ref.dart';
import '../tasks/task_request.dart';
import '../tasks/task_result.dart';
import 'evidence_codec.dart';
import 'json_reader.dart';
import 'payload_codec.dart';
import 'task_codec.dart';

abstract final class RefCodec {
  static Map<String, Object?> toJson(Ref ref) => {
    'key': ref.key,
    'version': ref.version,
    'sha256': ref.sha256.value,
  };

  static Ref read(JsonReader r) => Ref(
    key: r.string('key'),
    version: r.integer('version'),
    sha256: r.parsed('sha256', Sha256.parse),
  );
}

/// JSON form of [TaskRequest]. It carries the schema version `v`.
final class TaskRequestCodec {
  const TaskRequestCodec(this.payloads);

  static const int version = 1;

  final PayloadRegistry payloads;

  Map<String, Object?> toJson(TaskRequest request) => {
    'v': version,
    'correlation': CorrelationCodec.toJson(request.correlation),
    'inputs': {
      for (final MapEntry(:key, :value) in request.inputs.entries)
        key: payloads.toJson(value),
    },
    'reads': [for (final ref in request.reads) RefCodec.toJson(ref)],
    'deadlineAt': request.deadlineAt.toString(),
    'language': request.language.name,
  };

  TaskRequest read(JsonReader r) {
    r.version(version);
    return TaskRequest(
      correlation: r.object('correlation', CorrelationCodec.read),
      inputs: r.entries('inputs', payloads.read),
      reads: r.objects('reads', RefCodec.read),
      deadlineAt: r.instant('deadlineAt'),
      language: r.choice('language', Language.values.asNameMap()),
    );
  }
}

/// JSON form of [TaskResult]. `status` decides which other fields it has.
final class TaskResultCodec {
  const TaskResultCodec(this.payloads);

  static const int version = 1;
  static const List<String> _statuses = [
    'ok',
    'partial',
    'failed',
    'cancelled',
  ];

  final PayloadRegistry payloads;

  Map<String, Object?> toJson(TaskResult result) {
    final evidence = [
      for (final item in result.evidence) EvidenceReferenceCodec.toJson(item),
    ];
    final gaps = [for (final gap in result.gaps) GapCodec.toJson(gap)];
    return {
      'v': version,
      'correlation': CorrelationCodec.toJson(result.correlation),
      'reads': [for (final ref in result.reads) RefCodec.toJson(ref)],
      'producedAt': result.producedAt.toString(),
      'implementationVersion': result.implementationVersion,
      ...switch (result) {
        TaskOk() => {
          'status': 'ok',
          'payload': payloads.toJson(result.payload),
          'evidence': evidence,
        },
        TaskPartial() => {
          'status': 'partial',
          'payload': payloads.toJson(result.payload),
          'evidence': evidence,
          'gaps': gaps,
        },
        TaskFailed() => {
          'status': 'failed',
          'error': TaskErrorCodec.toJson(result.error),
          'gaps': gaps,
        },
        TaskCancelled() => {'status': 'cancelled'},
      },
    };
  }

  TaskResult read(JsonReader r) {
    r.version(version);
    final status = r.choice('status', {for (final s in _statuses) s: s});
    final correlation = r.object('correlation', CorrelationCodec.read);
    final reads = r.objects('reads', RefCodec.read);
    final producedAt = r.instant('producedAt');
    final implementation = r.string('implementationVersion');

    // Fields belonging to another status are left unread, so are rejected.
    return switch (status) {
      'ok' => TaskOk(
        correlation: correlation,
        reads: reads,
        producedAt: producedAt,
        implementationVersion: implementation,
        payload: r.object('payload', payloads.read),
        evidence: _evidence(r),
      ),
      'partial' => TaskPartial(
        correlation: correlation,
        reads: reads,
        producedAt: producedAt,
        implementationVersion: implementation,
        payload: r.object('payload', payloads.read),
        evidence: _evidence(r),
        gaps: r.objects('gaps', GapCodec.read),
      ),
      'failed' => TaskFailed(
        correlation: correlation,
        reads: reads,
        producedAt: producedAt,
        implementationVersion: implementation,
        error: r.object('error', TaskErrorCodec.read),
        gaps: r.objects('gaps', GapCodec.read),
      ),
      _ => TaskCancelled(
        correlation: correlation,
        reads: reads,
        producedAt: producedAt,
        implementationVersion: implementation,
      ),
    };
  }

  static List<EvidenceReference> _evidence(JsonReader r) => r.objects(
    'evidence',
    EvidenceReferenceCodec.read,
    max: TaskResult.maxEvidence,
  );
}
