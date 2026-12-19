import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

/// Pure deterministic graph queries for readiness and correction replay.
class DependencyEngine {
  DependencyEngine({required this.plan, required this.catalog}) {
    if (plan.catalogVersion != catalog.version ||
        plan.turn.turnId != catalog.turnId ||
        plan.turn.revision != catalog.revision ||
        plan.turn.mode != catalog.mode ||
        plan.turn.policyVersion != catalog.policyVersion) {
      throw ArgumentError('Plan and operation catalog do not match.');
    }
    if (plan.tasks.isEmpty || plan.tasks.length > dependencyEngineMaxTasks) {
      throw ArgumentError('Plan task count is outside engine limits.');
    }
    _tasksById = {for (final task in plan.tasks) task.id: task};
    if (_tasksById.length != plan.tasks.length) {
      throw ArgumentError('Plan task identifiers must be unique.');
    }
    final reverse = {for (final task in plan.tasks) task.id: <String>{}};
    for (final task in plan.tasks) {
      for (final dependency in task.dependencies) {
        if (!reverse.containsKey(dependency) || dependency == task.id) {
          throw ArgumentError('Plan contains an invalid dependency.');
        }
        reverse[dependency]!.add(task.id);
      }
    }
    _dependentsByTask = reverse.map(
      (key, value) => MapEntry(key, Set<String>.unmodifiable(value)),
    );
    _consumersByInput = <String, Set<String>>{};
    for (final task in plan.tasks) {
      for (final binding in task.inputs.values) {
        if (binding.sourceKind == InputSourceKind.turnInput) {
          _consumersByInput
              .putIfAbsent(binding.sourceId!, () => <String>{})
              .add(task.id);
        }
      }
    }
  }

  final ValidatedPlan plan;
  final OperationCatalog catalog;
  late final Map<String, ValidatedTask> _tasksById;
  late final Map<String, Set<String>> _dependentsByTask;
  late final Map<String, Set<String>> _consumersByInput;

  DependencyAssessment assess(WorkflowSnapshot snapshot) {
    final records = _recordsFor(snapshot, plan.turn.revision);
    final ready = <String>[];
    final blocked = <BlockedTask>[];
    final gaps = <SettledGap>[];
    final inFlight = <String>[];
    for (final task in plan.tasks) {
      final record = records[task.id]!;
      if (_isAccepted(task.id, record, snapshot)) continue;
      if (_isInFlight(record.state)) {
        // An attempt is claimed or running: not dispatchable, not settled.
        inFlight.add(task.id);
        continue;
      }
      if (_isSettledFailure(task.id, records, snapshot, <String>{})) {
        gaps.add(
          SettledGap(
            taskId: task.id,
            reason: record.blockedReason ?? record.state.name,
          ),
        );
        continue;
      }
      final waitingOn = <String>[];
      final failedDependencies = <String>[];
      for (final dependencyId in task.dependencies) {
        final dependency = records[dependencyId]!;
        if (_isAccepted(dependencyId, dependency, snapshot)) continue;
        if (_isSettledFailure(dependencyId, records, snapshot, <String>{})) {
          failedDependencies.add(dependencyId);
        } else {
          waitingOn.add(dependencyId);
        }
      }
      if (failedDependencies.isNotEmpty) {
        final reason =
            'Required task failed: ${failedDependencies.join(', ')}.';
        blocked.add(
          BlockedTask(
            taskId: task.id,
            reason: reason,
            waitingOn: failedDependencies,
            settled: true,
          ),
        );
        gaps.add(SettledGap(taskId: task.id, reason: reason));
      } else if (waitingOn.isNotEmpty) {
        blocked.add(
          BlockedTask(
            taskId: task.id,
            reason: 'Waiting for required tasks: ${waitingOn.join(', ')}.',
            waitingOn: waitingOn,
            settled: false,
          ),
        );
      } else if (_canBeDispatched(record.state)) {
        ready.add(task.id);
      }
    }
    return DependencyAssessment(
      readyTaskIds: ready,
      blockedTasks: blocked,
      settledGaps: gaps,
      inFlightTaskIds: inFlight,
    );
  }

  /// Computes conservative replay impact for a same-workflow correction.
  /// Reuse candidates must still be carried forward under the new revision by
  /// the Workflow Executor and Blackboard.
  CorrectionImpact analyzeCorrection({
    required WorkflowSnapshot previousSnapshot,
    required ResolvedTurn previousTurn,
    required Set<String> changedInputSlots,
    required Map<String, ConsumedInputVersion> currentInputVersions,
    required DateTime now,
  }) {
    if (previousSnapshot.turnId != plan.turn.turnId ||
        previousSnapshot.revision != previousTurn.revision ||
        previousTurn.turnId != plan.turn.turnId ||
        plan.turn.revision != previousTurn.revision + 1) {
      throw ArgumentError('Correction must advance this turn by one revision.');
    }
    final previousRecords = _recordsFor(
      previousSnapshot,
      previousTurn.revision,
    );

    // A changed slot that no task consumes affects nothing; it is not an error
    // (the correction may only touch context the plan does not read).
    final affected = <String>{};
    final queue = <String>[];
    for (final slot in changedInputSlots) {
      for (final consumer in _consumersByInput[slot] ?? const <String>{}) {
        if (affected.add(consumer)) queue.add(consumer);
      }
    }
    for (var index = 0; index < queue.length; index++) {
      for (final dependent
          in _dependentsByTask[queue[index]] ?? const <String>{}) {
        if (affected.add(dependent)) queue.add(dependent);
      }
    }

    final reusable = <String, TaskResult>{};
    final rejected = <String, String>{};
    for (final task in plan.tasks) {
      final result = previousSnapshot.acceptedResults[task.id];
      if (result == null) continue;
      if (affected.contains(task.id)) {
        rejected[task.id] = 'A changed input affects this task.';
        continue;
      }
      final reason = _reuseRejection(
        task: task,
        result: result,
        previousSnapshot: previousSnapshot,
        previousRecord: previousRecords[task.id]!,
        previousTurn: previousTurn,
        currentInputVersions: currentInputVersions,
        now: now,
      );
      if (reason == null) {
        reusable[task.id] = result;
      } else {
        rejected[task.id] = reason;
      }
    }
    return CorrectionImpact(
      affectedTaskIds: affected,
      reusableResults: reusable,
      rejectedResults: rejected,
    );
  }

  /// Computes replay impact when the Judge asks for targeted task refinement.
  CorrectionImpact analyzeTaskRevision({
    required WorkflowSnapshot previousSnapshot,
    required ResolvedTurn previousTurn,
    required Set<String> requestedTaskIds,
    required Map<String, ConsumedInputVersion> currentInputVersions,
    required DateTime now,
  }) {
    if (previousSnapshot.turnId != plan.turn.turnId ||
        previousSnapshot.revision != previousTurn.revision ||
        previousTurn.turnId != plan.turn.turnId ||
        plan.turn.revision != previousTurn.revision + 1) {
      throw ArgumentError(
        'Task revision must advance this turn by one revision.',
      );
    }
    final previousRecords = _recordsFor(
      previousSnapshot,
      previousTurn.revision,
    );
    if (requestedTaskIds.isEmpty ||
        requestedTaskIds.any((taskId) => !_tasksById.containsKey(taskId))) {
      throw ArgumentError('Judge revision must identify known task IDs.');
    }
    final affected = <String>{};
    final queue = <String>[];
    for (final taskId in requestedTaskIds) {
      if (affected.add(taskId)) queue.add(taskId);
    }
    for (var index = 0; index < queue.length; index++) {
      for (final dependent
          in _dependentsByTask[queue[index]] ?? const <String>{}) {
        if (affected.add(dependent)) queue.add(dependent);
      }
    }
    final reusable = <String, TaskResult>{};
    final rejected = <String, String>{};
    for (final task in plan.tasks) {
      final result = previousSnapshot.acceptedResults[task.id];
      if (result == null) continue;
      if (affected.contains(task.id)) {
        rejected[task.id] = 'Judge requested this task or a prerequisite.';
        continue;
      }
      final reason = _reuseRejection(
        task: task,
        result: result,
        previousSnapshot: previousSnapshot,
        previousRecord: previousRecords[task.id]!,
        previousTurn: previousTurn,
        currentInputVersions: currentInputVersions,
        now: now,
      );
      if (reason == null) {
        reusable[task.id] = result;
      } else {
        rejected[task.id] = reason;
      }
    }
    return CorrectionImpact(
      affectedTaskIds: affected,
      reusableResults: reusable,
      rejectedResults: rejected,
    );
  }

  String? _reuseRejection({
    required ValidatedTask task,
    required TaskResult result,
    required WorkflowSnapshot previousSnapshot,
    required TaskRecordSnapshot previousRecord,
    required ResolvedTurn previousTurn,
    required Map<String, ConsumedInputVersion> currentInputVersions,
    required DateTime now,
  }) {
    final correlation = result.correlation;
    // A carried-forward result keeps the revision that produced it, so reuse
    // may chain across several corrections. It must still be the result the
    // previous revision exposes for this task.
    if (correlation.turnId != plan.turn.turnId ||
        correlation.revision > previousSnapshot.revision ||
        previousRecord.activeResultRevision != correlation.revision ||
        correlation.taskId != task.id ||
        correlation.operationId != task.operationId ||
        (result.status != TaskResultStatus.succeeded &&
            result.status != TaskResultStatus.partial)) {
      return 'The prior result has invalid task correlation or status.';
    }
    if (correlation.policyVersion != plan.turn.policyVersion ||
        previousTurn.policyVersion != plan.turn.policyVersion ||
        previousTurn.mode != plan.turn.mode ||
        !_samePermissions(previousTurn.permissions, plan.turn.permissions) ||
        !plan.turn.allowedSites.contains(correlation.site)) {
      return 'Execution policy, mode or permissions changed.';
    }
    final operation = catalog.operation(task.operationId);
    if (operation == null ||
        operation.contractVersion != correlation.contractVersion) {
      return 'The operation contract changed.';
    }
    final requiredReads = task.inputs.values
        .where(
          (binding) => binding.sourceKind != InputSourceKind.absentOptional,
        )
        .length;
    if (result.reads.length < requiredReads) {
      return 'The prior result does not record every declared input read.';
    }
    for (final read in result.reads) {
      final current = currentInputVersions[read.key];
      if (current == null ||
          current.version != read.version ||
          current.digest != read.digest) {
        return 'A consumed input version is unavailable or changed.';
      }
    }
    for (final evidence in result.evidence) {
      if (evidence.freshness == EvidenceFreshness.expired ||
          evidence.freshness == EvidenceFreshness.unknown ||
          (evidence.validUntil != null && evidence.validUntil!.isBefore(now))) {
        return 'The prior result contains stale or unverified evidence.';
      }
    }
    return null;
  }

  Map<String, TaskRecordSnapshot> _recordsFor(
    WorkflowSnapshot snapshot,
    int expectedRevision,
  ) {
    if (snapshot.turnId != plan.turn.turnId ||
        snapshot.revision != expectedRevision) {
      throw ArgumentError('Workflow snapshot does not match this turn.');
    }
    final records = {
      for (final record in snapshot.tasks) record.taskId: record,
    };
    if (records.length != snapshot.tasks.length ||
        records.length != _tasksById.length ||
        !_tasksById.keys.every(records.containsKey)) {
      throw ArgumentError(
        'Workflow snapshot task set does not match the plan.',
      );
    }
    for (final task in plan.tasks) {
      final record = records[task.id]!;
      final actualDependencies = record.dependencies.toSet();
      if (actualDependencies.length != task.dependencies.length ||
          !actualDependencies.containsAll(task.dependencies)) {
        throw ArgumentError(
          'Workflow snapshot dependencies do not match plan.',
        );
      }
      if (record.state == TaskState.succeeded &&
              !_hasResult(
                task.id,
                record,
                TaskResultStatus.succeeded,
                snapshot,
              ) ||
          record.state == TaskState.partial &&
              !_hasResult(
                task.id,
                record,
                TaskResultStatus.partial,
                snapshot,
              )) {
        throw ArgumentError(
          'Snapshot task state has no matching accepted result.',
        );
      }
    }
    return records;
  }

  bool _hasResult(
    String taskId,
    TaskRecordSnapshot record,
    TaskResultStatus status,
    WorkflowSnapshot snapshot,
  ) {
    final result = snapshot.acceptedResults[taskId];
    return result != null &&
        result.correlation.turnId == snapshot.turnId &&
        result.correlation.revision == record.activeResultRevision &&
        record.activeResultRevision! <= snapshot.revision &&
        result.correlation.taskId == taskId &&
        result.status == status;
  }

  bool _isAccepted(
    String taskId,
    TaskRecordSnapshot record,
    WorkflowSnapshot snapshot,
  ) =>
      (record.state == TaskState.succeeded &&
          _hasResult(taskId, record, TaskResultStatus.succeeded, snapshot)) ||
      (record.state == TaskState.partial &&
          _hasResult(taskId, record, TaskResultStatus.partial, snapshot));

  bool _isSettledFailure(
    String taskId,
    Map<String, TaskRecordSnapshot> records,
    WorkflowSnapshot snapshot,
    Set<String> visiting,
  ) {
    final record = records[taskId]!;
    if (record.state == TaskState.failed ||
        record.state == TaskState.timedOut ||
        record.state == TaskState.cancelled) {
      return true;
    }
    // A blocked task is settled only when a prerequisite has itself reached
    // an unrecoverable failure. Resource waits and other temporary blocks can
    // then be retried when their conditions change.
    if (record.state != TaskState.blocked || !visiting.add(taskId)) {
      return false;
    }
    for (final dependencyId in _tasksById[taskId]!.dependencies) {
      final dependency = records[dependencyId]!;
      if (!_isAccepted(dependencyId, dependency, snapshot) &&
          _isSettledFailure(dependencyId, records, snapshot, visiting)) {
        visiting.remove(taskId);
        return true;
      }
    }
    visiting.remove(taskId);
    return false;
  }

  bool _isInFlight(TaskState state) =>
      state == TaskState.dispatching || state == TaskState.running;

  bool _canBeDispatched(TaskState state) =>
      state == TaskState.pending ||
      state == TaskState.ready ||
      state == TaskState.waiting ||
      state == TaskState.blocked ||
      state == TaskState.invalidated;

  bool _samePermissions(
    ExecutionPermissions left,
    ExecutionPermissions right,
  ) =>
      left.allowCloudDelegation == right.allowCloudDelegation &&
      left.shareLocation == right.shareLocation &&
      left.shareCropContext == right.shareCropContext &&
      left.shareImage == right.shareImage;
}

class DependencyAssessment {
  DependencyAssessment({
    required List<String> readyTaskIds,
    required List<BlockedTask> blockedTasks,
    required List<SettledGap> settledGaps,
    List<String> inFlightTaskIds = const [],
  }) : readyTaskIds = List.unmodifiable(readyTaskIds),
       blockedTasks = List.unmodifiable(blockedTasks),
       settledGaps = List.unmodifiable(settledGaps),
       inFlightTaskIds = List.unmodifiable(inFlightTaskIds);

  final List<String> readyTaskIds;
  final List<BlockedTask> blockedTasks;
  final List<SettledGap> settledGaps;

  /// Tasks with a claimed or running attempt (`dispatching`/`running`). They
  /// are neither ready nor settled, so a workflow is only terminal when this
  /// list is empty.
  final List<String> inFlightTaskIds;

  /// True when nothing is ready, nothing is in flight and every blocked task
  /// is permanently blocked by a settled failure.
  bool get isTerminal =>
      readyTaskIds.isEmpty &&
      inFlightTaskIds.isEmpty &&
      blockedTasks.every((blocked) => blocked.settled);
}

class BlockedTask {
  BlockedTask({
    required this.taskId,
    required this.reason,
    required List<String> waitingOn,
    required this.settled,
  }) : waitingOn = List.unmodifiable(waitingOn);

  final String taskId;
  final String reason;
  final List<String> waitingOn;
  final bool settled;
}

class SettledGap {
  const SettledGap({required this.taskId, required this.reason});

  final String taskId;
  final String reason;
}

class CorrectionImpact {
  CorrectionImpact({
    required Set<String> affectedTaskIds,
    required Map<String, TaskResult> reusableResults,
    required Map<String, String> rejectedResults,
  }) : affectedTaskIds = Set.unmodifiable(affectedTaskIds),
       reusableResults = Map.unmodifiable(reusableResults),
       rejectedResults = Map.unmodifiable(rejectedResults);

  final Set<String> affectedTaskIds;
  final Map<String, TaskResult> reusableResults;
  final Map<String, String> rejectedResults;
}
