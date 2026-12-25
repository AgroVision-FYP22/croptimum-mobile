import '../agents/operation_spec.dart';
import '../evidence/evidence_reference.dart';
import '../evidence/finding.dart';
import '../execution/resolved_turn.dart';

enum TaskState {
  pending,
  ready,
  dispatching,
  running,
  waiting,
  succeeded,
  partial,
  blocked,
  failed,
  timedOut,
  invalidated,
  cancelled,
}

enum TaskResultStatus { succeeded, partial, failed, cancelled }

/// Value paired with its registered logical type at a worker boundary.
class TypedValue {
  const TypedValue({required this.type, required this.value});

  final ValueType type;
  final Object value;
}

class ConsumedInputVersion {
  /// Validated with [ArgumentError] (not `assert`) so release builds enforce
  /// the same provenance rules as debug builds.
  ConsumedInputVersion({
    required this.key,
    required this.version,
    required this.digest,
  }) {
    if (key.isEmpty) throw ArgumentError.value(key, 'key', 'must be non-empty');
    if (version < 1) {
      throw ArgumentError.value(version, 'version', 'must be positive');
    }
    if (digest.isEmpty) {
      throw ArgumentError.value(digest, 'digest', 'must be non-empty');
    }
  }

  final String key;
  final int version;
  final String digest;
}

/// Namespaced logical key for an accepted task output in Blackboard versions.
String taskOutputVersionKey(String taskId) {
  if (taskId.isEmpty) throw ArgumentError.value(taskId, 'taskId');
  return 'task-output:$taskId';
}

bool isTaskOutputVersionKey(String key) => key.startsWith('task-output:');

/// Namespaced key for a fact about how a turn input was obtained, such as
/// `approximate_location`. It is recorded with the turn inputs so the answer
/// can say it; no task reads it.
String turnNoteVersionKey(String name) {
  if (name.isEmpty || name.contains(':')) {
    throw ArgumentError.value(name, 'name');
  }
  return 'note:$name';
}

bool isTurnNoteVersionKey(String key) => key.startsWith('note:');

/// The note name in [key], which must satisfy [isTurnNoteVersionKey].
String turnNoteName(String key) {
  if (!isTurnNoteVersionKey(key) || key.length == 5) {
    throw ArgumentError.value(key, 'key');
  }
  return key.substring(5);
}

class TaskCorrelation {
  TaskCorrelation({
    required this.turnId,
    required this.revision,
    required this.taskId,
    required this.invocationId,
    required this.requestId,
    required this.attempt,
    required this.operationId,
    required this.implementationId,
    required this.site,
    required this.inputDigest,
    required this.contractVersion,
    required this.policyVersion,
  }) {
    if (turnId.isEmpty ||
        taskId.isEmpty ||
        invocationId.isEmpty ||
        requestId.isEmpty) {
      throw ArgumentError('Task correlation identifiers must be non-empty.');
    }
    if (revision < 1 || attempt < 1 || contractVersion < 1) {
      throw ArgumentError(
        'Revision, attempt, and contract version must be positive.',
      );
    }
    if (implementationId.isEmpty ||
        inputDigest.isEmpty ||
        policyVersion.isEmpty) {
      throw ArgumentError(
        'Implementation, digest, and policy version are required.',
      );
    }
  }

  final String turnId;
  final int revision;
  final String taskId;
  final String invocationId;
  final String requestId;
  final int attempt;
  final OperationId operationId;
  final String implementationId;
  final ExecutionSite site;
  final String inputDigest;
  final int contractVersion;
  final String policyVersion;
}

class TaskInvocation {
  TaskInvocation({
    required this.correlation,
    required Map<String, TypedValue> inputs,
    required List<ConsumedInputVersion> reads,
    required this.deadline,
    required this.locale,
    required this.cancellation,
  }) : inputs = Map.unmodifiable(inputs),
       reads = List.unmodifiable(reads);

  final TaskCorrelation correlation;
  final Map<String, TypedValue> inputs;
  final List<ConsumedInputVersion> reads;
  final DateTime deadline;
  final String locale;
  final Future<void> cancellation;
}

class TaskFailure {
  const TaskFailure({
    required this.code,
    required this.retryable,
    this.retryAfter,
    this.safeDetail,
  });

  final TaskFailureCode code;
  final bool retryable;
  final Duration? retryAfter;
  final String? safeDetail;
}

enum TaskFailureCode {
  invalidInput,
  unsupported,
  denied,
  incompatible,
  badResult,
  conflict,
  unavailable,
  pressure,
  timeout,
  rateLimited,
  network,
  interrupted,
  auth,
  stale,
  cancelled,
}

class TaskOutcome {
  TaskOutcome({
    required this.correlation,
    required this.status,
    this.payload,
    List<Finding> findings = const [],
    List<ConsumedInputVersion> reads = const [],
    List<EvidenceReference> evidence = const [],
    List<String> gaps = const [],
    this.failure,
    this.outputDigest,
    required this.producedAt,
    required this.implementationVersion,
  }) : findings = List.unmodifiable(findings),
       reads = List.unmodifiable(reads),
       evidence = List.unmodifiable(evidence),
       gaps = List.unmodifiable(gaps) {
    final hasPayload = payload != null || findings.isNotEmpty;
    final valid = switch (status) {
      TaskResultStatus.succeeded =>
        hasPayload &&
            failure == null &&
            gaps.isEmpty &&
            outputDigest != null &&
            outputDigest!.isNotEmpty,
      TaskResultStatus.partial =>
        hasPayload &&
            failure == null &&
            gaps.isNotEmpty &&
            outputDigest != null &&
            outputDigest!.isNotEmpty,
      TaskResultStatus.failed || TaskResultStatus.cancelled =>
        !hasPayload && failure != null && outputDigest == null,
    };
    if (!valid) throw ArgumentError('Task result fields do not match status.');
    final violation = findingsViolation(this.findings, {
      for (final reference in this.evidence) reference.id,
    });
    if (violation != null) {
      throw ArgumentError('${violation.field}: ${violation.message}');
    }
  }

  final TaskCorrelation correlation;
  final TaskResultStatus status;
  final TypedValue? payload;

  /// Everything a cloud worker found, or none for a local worker. When there
  /// are any, they are shown instead of [payload], which may then be missing.
  ///
  /// [outputDigest] must cover them, so that a changed one is noticed.
  final List<Finding> findings;
  final List<ConsumedInputVersion> reads;
  final List<EvidenceReference> evidence;
  final List<String> gaps;
  final TaskFailure? failure;

  /// Stable digest of the canonical typed output payload. Required for
  /// accepted results so Blackboard can version downstream task reads.
  final String? outputDigest;
  final DateTime producedAt;
  final String implementationVersion;
}

enum TaskProgressStage { queued, running, validating }

class TaskProgress {
  const TaskProgress({
    required this.correlation,
    required this.sequence,
    required this.stage,
    this.safeDetail,
  });

  final TaskCorrelation correlation;
  final int sequence;
  final TaskProgressStage stage;
  final String? safeDetail;
}

class CancelTaskRequest {
  const CancelTaskRequest({required this.correlation, required this.reason});

  final TaskCorrelation correlation;
  final String reason;
}
