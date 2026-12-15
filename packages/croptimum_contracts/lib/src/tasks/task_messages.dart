import '../agents/operation_spec.dart';
import '../execution/resolved_turn.dart';
import '../planning/planning_messages.dart';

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
  const ConsumedInputVersion({
    required this.key,
    required this.version,
    required this.digest,
  });

  final String key;
  final int version;
  final String digest;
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

class TaskRequest {
  TaskRequest({
    required this.correlation,
    required Map<String, TypedValue> inputs,
    required List<ConsumedInputVersion> reads,
    required this.deadline,
    required this.locale,
  }) : inputs = Map.unmodifiable(inputs),
       reads = List.unmodifiable(reads);

  final TaskCorrelation correlation;
  final Map<String, TypedValue> inputs;
  final List<ConsumedInputVersion> reads;
  final DateTime deadline;
  final String locale;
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

enum EvidenceKind { document, observation, forecast, model, user }

enum EvidenceFreshness { current, dated, expired, unknown }

class EvidenceReference {
  const EvidenceReference({
    required this.id,
    required this.version,
    required this.taskId,
    required this.sourceId,
    required this.sourceVersion,
    required this.kind,
    required this.locator,
    required this.sha256,
    required this.retrievedAt,
    required this.freshness,
    this.issuedAt,
    this.validFrom,
    this.validUntil,
    this.region,
    this.unit,
    this.uncertainty,
  });

  final String id;
  final int version;
  final String taskId;
  final String sourceId;
  final String sourceVersion;
  final EvidenceKind kind;
  final String locator;
  final String sha256;
  final DateTime retrievedAt;
  final DateTime? issuedAt;
  final DateTime? validFrom;
  final DateTime? validUntil;
  final String? region;
  final String? unit;
  final String? uncertainty;
  final EvidenceFreshness freshness;
}

class TaskResult {
  TaskResult({
    required this.correlation,
    required this.status,
    this.payload,
    List<ConsumedInputVersion> reads = const [],
    List<EvidenceReference> evidence = const [],
    List<String> gaps = const [],
    this.failure,
    required this.producedAt,
    required this.implementationVersion,
  }) : reads = List.unmodifiable(reads),
       evidence = List.unmodifiable(evidence),
       gaps = List.unmodifiable(gaps) {
    final hasPayload = payload != null;
    final valid = switch (status) {
      TaskResultStatus.succeeded =>
        hasPayload && failure == null && gaps.isEmpty,
      TaskResultStatus.partial =>
        hasPayload && failure == null && gaps.isNotEmpty,
      TaskResultStatus.failed ||
      TaskResultStatus.cancelled => !hasPayload && failure != null,
    };
    if (!valid) throw ArgumentError('Task result fields do not match status.');
  }

  final TaskCorrelation correlation;
  final TaskResultStatus status;
  final TypedValue? payload;
  final List<ConsumedInputVersion> reads;
  final List<EvidenceReference> evidence;
  final List<String> gaps;
  final TaskFailure? failure;
  final DateTime producedAt;
  final String implementationVersion;
}

class PlacementRequest {
  PlacementRequest({
    required this.turn,
    required this.task,
    required List<ImplementationDescriptor> candidates,
    required this.availability,
    required this.inputDigest,
    required this.resources,
    required this.network,
    required this.budget,
    this.localInferenceEstimate,
  }) : candidates = List.unmodifiable(candidates),
       availability = Map.unmodifiable(availability);

  final ResolvedTurn turn;
  final ValidatedTask task;
  final List<ImplementationDescriptor> candidates;
  final Map<String, ImplementationAvailability> availability;
  final String inputDigest;
  final ResourceSnapshot resources;
  final NetworkSnapshot network;
  final ExecutionBudget budget;
  final LocalInferenceEstimate? localInferenceEstimate;
}

enum ThermalState { nominal, light, moderate, severe, critical, unavailable }

class ResourceSnapshot {
  ResourceSnapshot({
    required this.observedAt,
    required this.availableMemoryBytes,
    required this.thermalState,
    this.batteryFraction,
    this.isCharging,
  }) {
    if (availableMemoryBytes < 0 ||
        (batteryFraction != null &&
            (batteryFraction! < 0 || batteryFraction! > 1))) {
      throw ArgumentError(
        'Resource measurements are outside their valid range.',
      );
    }
  }

  final DateTime observedAt;
  final int availableMemoryBytes;
  final ThermalState thermalState;
  final double? batteryFraction;
  final bool? isCharging;
}

class NetworkSnapshot {
  NetworkSnapshot({
    required this.observedAt,
    required this.connected,
    this.metered,
    this.estimatedUpstreamBytesPerSecond,
    this.estimatedDownstreamBytesPerSecond,
    this.roundTripTime,
  }) {
    if ((estimatedUpstreamBytesPerSecond != null &&
            estimatedUpstreamBytesPerSecond! < 0) ||
        (estimatedDownstreamBytesPerSecond != null &&
            estimatedDownstreamBytesPerSecond! < 0) ||
        (roundTripTime != null && roundTripTime!.isNegative)) {
      throw ArgumentError('Network measurements cannot be negative.');
    }
  }

  final DateTime observedAt;
  final bool connected;
  final bool? metered;
  final int? estimatedUpstreamBytesPerSecond;
  final int? estimatedDownstreamBytesPerSecond;
  final Duration? roundTripTime;
}

class ExecutionBudget {
  ExecutionBudget({
    required this.deadline,
    required this.remainingMemoryBytes,
    required this.remainingTransferBytes,
    required this.remainingAttempts,
  }) {
    if (remainingMemoryBytes < 0 ||
        remainingTransferBytes < 0 ||
        remainingAttempts < 0) {
      throw ArgumentError('Remaining execution budgets cannot be negative.');
    }
  }

  final DateTime deadline;
  final int remainingMemoryBytes;
  final int remainingTransferBytes;
  final int remainingAttempts;
}

/// Read-only local AI cost hint; it does not allocate or restore KV state.
class LocalInferenceEstimate {
  LocalInferenceEstimate({
    required this.estimatedLatency,
    this.estimatedEnergyMicrojoules,
    this.compatiblePrefixTokens,
    this.totalPrefixTokens,
  }) {
    if (estimatedLatency.isNegative ||
        (estimatedEnergyMicrojoules != null &&
            estimatedEnergyMicrojoules! < 0) ||
        (compatiblePrefixTokens != null && compatiblePrefixTokens! < 0) ||
        (totalPrefixTokens != null && totalPrefixTokens! < 0) ||
        (compatiblePrefixTokens != null &&
            totalPrefixTokens != null &&
            compatiblePrefixTokens! > totalPrefixTokens!)) {
      throw ArgumentError('Local inference estimate is inconsistent.');
    }
  }

  final Duration estimatedLatency;
  final int? estimatedEnergyMicrojoules;
  final int? compatiblePrefixTokens;
  final int? totalPrefixTokens;
}

enum PlacementStatus { selected, wait, unavailable }

class PlacementDecision {
  PlacementDecision({
    required this.status,
    this.implementationId,
    this.site,
    this.reason,
    this.retryWhenConditionsChange = false,
  }) {
    final selected = status == PlacementStatus.selected;
    if (selected != (implementationId != null && site != null)) {
      throw ArgumentError(
        'A selected placement must include exactly one implementation and site.',
      );
    }
    if (status != PlacementStatus.selected &&
        (implementationId != null || site != null)) {
      throw ArgumentError(
        'An infeasible placement cannot include an implementation.',
      );
    }
    if (status != PlacementStatus.selected &&
        (reason == null || reason!.isEmpty)) {
      throw ArgumentError('An infeasible placement requires a reason.');
    }
    if (status != PlacementStatus.wait && retryWhenConditionsChange) {
      throw ArgumentError(
        'Only a waiting placement can request reconsideration.',
      );
    }
  }

  final PlacementStatus status;
  final String? implementationId;
  final ExecutionSite? site;
  final String? reason;
  final bool retryWhenConditionsChange;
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

enum WorkflowEventType {
  turnStarted,
  planning,
  validating,
  clarificationNeeded,
  taskStateChanged,
  waitingForResources,
  synthesizing,
  judging,
  completed,
  abstained,
  failed,
  cancelled,
}

/// Safe progress message for the Chat Repository and UI.
class WorkflowEvent {
  const WorkflowEvent({
    required this.turnId,
    required this.revision,
    required this.sequence,
    required this.type,
    this.taskId,
    this.taskState,
    this.safeSummary,
    this.outcome,
  });

  final String turnId;
  final int revision;
  final int sequence;
  final WorkflowEventType type;
  final String? taskId;
  final TaskState? taskState;
  final String? safeSummary;
  final TurnOutcome? outcome;
}

enum TurnOutcomeStatus {
  completed,
  needsInput,
  partial,
  abstained,
  failed,
  timedOut,
  cancelled,
}

class TurnOutcome {
  const TurnOutcome({
    required this.turnId,
    required this.revision,
    required this.status,
    this.finalText,
    this.safeReason,
  });

  final String turnId;
  final int revision;
  final TurnOutcomeStatus status;
  final String? finalText;
  final String? safeReason;
}
