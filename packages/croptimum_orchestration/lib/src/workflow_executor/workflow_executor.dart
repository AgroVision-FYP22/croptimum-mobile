import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../dependency_engine/dependency_engine.dart';
import 'constants.dart';

abstract interface class TaskPlacementCoordinator {
  Future<PlacementDecision> place(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  );

  Future<ImplementationDescriptor?> implementation(String implementationId);
}

abstract interface class TaskInputResolver {
  Future<ResolvedTaskInputs> resolve({
    required ValidatedTask task,
    required WorkflowSnapshot snapshot,
    required ImplementationDescriptor implementation,
  });
}

abstract interface class TaskRunner {
  Future<TaskResult> run(TaskRequest request);
}

abstract interface class RequestIdentityGenerator {
  String createId();
}

abstract interface class WorkflowFinalizer {
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  });
}

class FinalizationProposal {
  FinalizationProposal({
    required this.decision,
    this.finalText,
    this.safeReason,
    Set<String> taskIdsToRevise = const {},
  }) : taskIdsToRevise = Set.unmodifiable(taskIdsToRevise) {
    final valid = switch (decision) {
      JudgeDecision.pass =>
        finalText != null &&
            finalText!.trim().isNotEmpty &&
            safeReason == null &&
            taskIdsToRevise.isEmpty,
      JudgeDecision.abstain =>
        safeReason != null &&
            safeReason!.trim().isNotEmpty &&
            finalText == null &&
            taskIdsToRevise.isEmpty,
      JudgeDecision.revise =>
        taskIdsToRevise.isNotEmpty && finalText == null && safeReason == null,
    };
    if (!valid) {
      throw ArgumentError(
        'Finalization fields do not match the Judge decision.',
      );
    }
  }

  final JudgeDecision decision;
  final String? finalText;
  final String? safeReason;
  final Set<String> taskIdsToRevise;
}

typedef OperationCatalogProvider = OperationCatalog Function(
  ValidatedPlan plan,
);

class ResolvedTaskInputs {
  ResolvedTaskInputs({
    required Map<String, TypedValue> values,
    required List<ConsumedInputVersion> reads,
    required this.digest,
  }) : values = Map.unmodifiable(values),
       reads = List.unmodifiable(reads) {
    if (digest.isEmpty) throw ArgumentError.value(digest, 'digest');
  }

  final Map<String, TypedValue> values;
  final List<ConsumedInputVersion> reads;
  final String digest;
}

enum WorkflowAdvanceStatus {
  progressed,
  waiting,
  readyToFinalize,
  completed,
  partial,
  needsInput,
  abstained,
  failed,
  timedOut,
  cancelled,
}

class WorkflowAdvanceReport {
  WorkflowAdvanceReport({
    required this.status,
    required this.snapshot,
    required this.assessment,
    required List<String> dispatchedTaskIds,
    required List<String> deferredTaskIds,
    this.outcome,
  }) : dispatchedTaskIds = List.unmodifiable(dispatchedTaskIds),
       deferredTaskIds = List.unmodifiable(deferredTaskIds);

  final WorkflowAdvanceStatus status;
  final WorkflowSnapshot snapshot;
  final DependencyAssessment assessment;
  final List<String> dispatchedTaskIds;
  final List<String> deferredTaskIds;
  final TurnOutcome? outcome;
}

/// Owns deterministic dispatch, task result acceptance and workflow progress.
class WorkflowExecutor {
  WorkflowExecutor({
    required this.stateStore,
    required this.catalogProvider,
    required this.placement,
    required this.inputResolver,
    required this.taskRunner,
    required this.identityGenerator,
    this.finalizer,
    this.maxTaskAttempts = defaultMaxTaskAttempts,
    this.retryDelay = defaultRetryDelay,
    this.maxJudgeRevisions = defaultMaxJudgeRevisions,
  }) {
    if (maxTaskAttempts < 1 || retryDelay.isNegative || maxJudgeRevisions < 0) {
      throw ArgumentError('Retry limits must be valid.');
    }
  }

  final WorkflowStateStore stateStore;
  final OperationCatalogProvider catalogProvider;
  final TaskPlacementCoordinator placement;
  final TaskInputResolver inputResolver;
  final TaskRunner taskRunner;
  final RequestIdentityGenerator identityGenerator;
  final WorkflowFinalizer? finalizer;
  final int maxTaskAttempts;
  final Duration retryDelay;
  final int maxJudgeRevisions;
  final Map<String, Completer<void>> _cancellations = {};
  final Set<String> _activeTurns = {};
  final Map<String, int> _judgeRevisionCounts = {};
  Future<void> _mutationQueue = Future<void>.value();

  Future<WorkflowAdvanceReport> start(StartTurnRequest request) async {
    final startCatalog = catalogProvider(request.plan);
    DependencyEngine(plan: request.plan, catalog: startCatalog);
    await stateStore.start(request);
    _judgeRevisionCounts[request.plan.turn.turnId] = 0;
    return advance(request.plan, request.deadline, locale: request.locale);
  }

  /// Opens a corrected same-workflow revision after conservative reuse checks.
  Future<WorkflowAdvanceReport> revise({
    required StartTurnRequest request,
    required WorkflowSnapshot previousSnapshot,
    required ResolvedTurn previousTurn,
    required Set<String> changedInputSlots,
    required Map<String, ConsumedInputVersion> currentInputVersions,
    DateTime? now,
  }) async {
    final nextPlan = request.plan;
    final nextCatalog = catalogProvider(nextPlan);
    final impact = DependencyEngine(plan: nextPlan, catalog: nextCatalog)
        .analyzeCorrection(
          previousSnapshot: previousSnapshot,
          previousTurn: previousTurn,
          changedInputSlots: changedInputSlots,
          currentInputVersions: currentInputVersions,
          now: now ?? DateTime.now(),
        );
    await stateStore.startRevision(
      StartRevisionRequest(
        nextTurn: request,
        expectedTurnId: previousTurn.turnId,
        expectedPreviousRevision: previousTurn.revision,
        currentInputVersions: currentInputVersions,
        affectedTaskIds: impact.affectedTaskIds,
        reusableResults: impact.reusableResults,
        invalidatedResultReasons: impact.rejectedResults,
      ),
    );
    _judgeRevisionCounts[nextPlan.turn.turnId] = 0;
    return advance(request.plan, request.deadline, locale: request.locale);
  }

  /// Advances ready work until no additional task can be claimed this pass.
  /// Calls are serialized per turn and remain phone-owned for the turn lifetime.
  Future<WorkflowAdvanceReport> advance(
    ValidatedPlan plan,
    DateTime deadline, {
    String locale = 'en',
  }) async {
    final turnCatalog = catalogProvider(plan);
    final dependencyEngine = DependencyEngine(plan: plan, catalog: turnCatalog);
    final key = _turnKey(plan.turn.turnId, plan.turn.revision);
    if (!_activeTurns.add(key)) {
      throw StateError('An advance is already active for this turn revision.');
    }
    final cancellation = _cancellations.putIfAbsent(key, Completer<void>.new);
    final dispatched = <String>{};
    final deferred = <String>{};
    try {
      while (true) {
        if (cancellation.isCompleted) {
          final snapshot = await stateStore.readSnapshot(
            plan.turn.turnId,
            plan.turn.revision,
          );
          return _report(
            WorkflowAdvanceStatus.cancelled,
            snapshot,
            dependencyEngine,
            dispatched,
            deferred,
          );
        }
        final snapshot = await stateStore.readSnapshot(
          plan.turn.turnId,
          plan.turn.revision,
        );
        if (snapshot.outcome != null) {
          return _outcomeReport(
            snapshot,
            dependencyEngine,
            dispatched,
            deferred,
          );
        }
        final assessment = dependencyEngine.assess(snapshot);
        final candidates = assessment.readyTaskIds
            .where(
              (taskId) =>
                  !dispatched.contains(taskId) && !deferred.contains(taskId),
            )
            .toList(growable: false);
        if (candidates.isEmpty) {
          final terminal =
              assessment.readyTaskIds.isEmpty &&
              assessment.blockedTasks.every((blocked) => blocked.settled);
          if (terminal && finalizer != null) {
            return await _finalize(
              plan: plan,
              catalog: turnCatalog,
              snapshot: snapshot,
              assessment: assessment,
              deadline: deadline,
              locale: locale,
              cancellation: cancellation,
              dispatched: dispatched,
              deferred: deferred,
            );
          }
          return WorkflowAdvanceReport(
            status: terminal
                ? WorkflowAdvanceStatus.readyToFinalize
                : dispatched.isEmpty
                ? WorkflowAdvanceStatus.waiting
                : WorkflowAdvanceStatus.progressed,
            snapshot: snapshot,
            assessment: assessment,
            dispatchedTaskIds: dispatched.toList()..sort(),
            deferredTaskIds: deferred.toList()..sort(),
          );
        }

        final claimed = <_ClaimedTask>[];
        for (final taskId in candidates) {
          if (cancellation.isCompleted) {
            break;
          }
          if (DateTime.now().isAfter(deadline)) {
            final latest = await stateStore.readSnapshot(
              plan.turn.turnId,
              plan.turn.revision,
            );
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: latest.sequence,
                taskId: taskId,
                state: TaskState.timedOut,
                reason: 'Turn deadline expired before dispatch.',
              ),
            );
            deferred.add(taskId);
            continue;
          }
          final current = await stateStore.readSnapshot(
            plan.turn.turnId,
            plan.turn.revision,
          );
          final currentAssessment = dependencyEngine.assess(current);
          if (!currentAssessment.readyTaskIds.contains(taskId)) continue;
          final task = plan.tasks.firstWhere(
            (candidate) => candidate.id == taskId,
          );
          PlacementDecision decision;
          try {
            decision = await placement.place(task, current);
          } on Object {
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: current.sequence,
                taskId: taskId,
                state: TaskState.waiting,
                reason: 'Placement could not be evaluated; retry when conditions change.',
              ),
            );
            deferred.add(taskId);
            continue;
          }
          if (decision.status != PlacementStatus.selected) {
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: current.sequence,
                taskId: taskId,
                state: decision.status == PlacementStatus.wait
                    ? TaskState.waiting
                    : TaskState.failed,
                reason: decision.reason!,
              ),
            );
            deferred.add(taskId);
            continue;
          }
          ImplementationDescriptor? implementation;
          try {
            implementation = await placement.implementation(
              decision.implementationId!,
            );
          } on Object {
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: current.sequence,
                taskId: taskId,
                state: TaskState.waiting,
                reason: 'Selected implementation is temporarily unavailable.',
              ),
            );
            deferred.add(taskId);
            continue;
          }
          final operation = turnCatalog.operation(task.operationId);
          if (implementation == null ||
              operation == null ||
              implementation.implementationId != decision.implementationId ||
              implementation.site != decision.site ||
              implementation.operationId != task.operationId ||
              implementation.contractVersion != operation.contractVersion ||
              (operation.locales.isNotEmpty &&
                  !operation.locales.contains(locale)) ||
              (implementation.supportedLocales.isNotEmpty &&
                  !implementation.supportedLocales.contains(locale)) ||
              !plan.turn.allowedSites.contains(implementation.site)) {
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: current.sequence,
                taskId: taskId,
                state: TaskState.failed,
                reason: 'Selected implementation does not match task policy.',
              ),
            );
            deferred.add(taskId);
            continue;
          }
          late final ResolvedTaskInputs inputs;
          try {
            inputs = await inputResolver.resolve(
              task: task,
              snapshot: current,
              implementation: implementation,
            );
          } on Object {
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: current.sequence,
                taskId: taskId,
                state: TaskState.waiting,
                reason: 'Task inputs are temporarily unavailable.',
              ),
            );
            deferred.add(taskId);
            continue;
          }
          final inputError = _validateResolvedInputs(task, inputs, turnCatalog);
          if (inputError != null) {
            await stateStore.deferTask(
              DeferTaskRequest(
                turnId: plan.turn.turnId,
                expectedRevision: plan.turn.revision,
                expectedSnapshotSequence: current.sequence,
                taskId: taskId,
                state: TaskState.failed,
                reason: inputError,
              ),
            );
            deferred.add(taskId);
            continue;
          }
          final requestId = identityGenerator.createId();
          final invocationId = identityGenerator.createId();
          if (requestId.isEmpty ||
              invocationId.isEmpty ||
              requestId == invocationId) {
            throw StateError(
              'Identity generator returned an empty identifier.',
            );
          }
          final taskRecord = current.tasks.firstWhere(
            (record) => record.taskId == taskId,
          );
          final correlation = TaskCorrelation(
            turnId: plan.turn.turnId,
            revision: plan.turn.revision,
            taskId: taskId,
            invocationId: invocationId,
            requestId: requestId,
            attempt: taskRecord.attemptCount + 1,
            operationId: task.operationId,
            implementationId: implementation.implementationId,
            site: implementation.site,
            inputDigest: inputs.digest,
            contractVersion: implementation.contractVersion,
            policyVersion: plan.turn.policyVersion,
          );
          final claim = await stateStore.claimTaskAttempt(
            ClaimTaskAttemptRequest(
              expectedRevision: plan.turn.revision,
              expectedSnapshotSequence: current.sequence,
              correlation: correlation,
              inputs: inputs.reads,
            ),
          );
          if (claim.status != ClaimTaskAttemptStatus.claimed) continue;
          claimed.add(
            _ClaimedTask(
              taskId: taskId,
              correlation: correlation,
              implementation: implementation,
              request: TaskRequest(
                correlation: correlation,
                inputs: inputs.values,
                reads: inputs.reads,
                deadline: deadline,
                locale: locale,
                cancellation: cancellation.future,
              ),
            ),
          );
          dispatched.add(taskId);
        }
        if (claimed.isEmpty) {
          final latest = await stateStore.readSnapshot(
            plan.turn.turnId,
            plan.turn.revision,
          );
          final latestAssessment = dependencyEngine.assess(latest);
          final terminal =
              latestAssessment.readyTaskIds.isEmpty &&
              latestAssessment.blockedTasks.every((blocked) => blocked.settled);
          if (terminal && finalizer != null) {
            return await _finalize(
              plan: plan,
              catalog: turnCatalog,
              snapshot: latest,
              assessment: latestAssessment,
              deadline: deadline,
              locale: locale,
              cancellation: cancellation,
              dispatched: dispatched,
              deferred: deferred,
            );
          }
          return WorkflowAdvanceReport(
            status: terminal
                ? WorkflowAdvanceStatus.readyToFinalize
                : WorkflowAdvanceStatus.waiting,
            snapshot: latest,
            assessment: latestAssessment,
            dispatchedTaskIds: dispatched.toList()..sort(),
            deferredTaskIds: deferred.toList()..sort(),
          );
        }
        await Future.wait(
          claimed.map(
            (task) =>
                _runClaimed(task, plan, turnCatalog, deadline, cancellation),
          ),
        );
      }
    } finally {
      _activeTurns.remove(key);
      _cancellations.remove(key);
    }
  }

  Future<WorkflowSnapshot> cancel(CancelTurnRequest request) async {
    final key = _turnKey(request.turnId, request.revision);
    final cancellation = _cancellations.putIfAbsent(key, Completer<void>.new);
    if (!cancellation.isCompleted) cancellation.complete();
    final snapshot = await stateStore.cancelTurn(request);
    if (!_activeTurns.contains(key)) _cancellations.remove(key);
    _judgeRevisionCounts.remove(request.turnId);
    return snapshot;
  }

  Future<WorkflowAdvanceReport> _finalize({
    required ValidatedPlan plan,
    required OperationCatalog catalog,
    required WorkflowSnapshot snapshot,
    required DependencyAssessment assessment,
    required DateTime deadline,
    required String locale,
    required Completer<void> cancellation,
    required Set<String> dispatched,
    required Set<String> deferred,
  }) async {
    if (cancellation.isCompleted) {
      return _report(
        WorkflowAdvanceStatus.cancelled,
        await stateStore.readSnapshot(plan.turn.turnId, plan.turn.revision),
        DependencyEngine(plan: plan, catalog: catalog),
        dispatched,
        deferred,
      );
    }
    if (DateTime.now().isAfter(deadline)) {
      return _completeOutcome(
        plan: plan,
        catalog: catalog,
        dispatched: dispatched,
        deferred: deferred,
        status: TurnOutcomeStatus.timedOut,
        safeReason: 'The turn deadline expired before final verification.',
      );
    }
    final finalizerPort = finalizer;
    if (finalizerPort == null) {
      return _report(
        WorkflowAdvanceStatus.readyToFinalize,
        snapshot,
        DependencyEngine(plan: plan, catalog: catalog),
        dispatched,
        deferred,
      );
    }
    late final FinalizationProposal proposal;
    try {
      proposal =
          await Future.any<FinalizationProposal>([
            finalizerPort.synthesizeAndJudge(
              snapshot: snapshot,
              gaps: assessment.settledGaps,
              locale: locale,
              deadline: deadline,
              cancellation: cancellation.future,
            ),
            cancellation.future.then(
              (_) => FinalizationProposal(
                decision: JudgeDecision.abstain,
                safeReason: 'Turn cancelled.',
              ),
            ),
          ]).timeout(
            deadline.difference(DateTime.now()),
            onTimeout: () => FinalizationProposal(
              decision: JudgeDecision.abstain,
              safeReason: 'Final verification exceeded the turn deadline.',
            ),
          );
    } on Object {
      if (cancellation.isCompleted) {
        return _report(
          WorkflowAdvanceStatus.cancelled,
          await stateStore.readSnapshot(plan.turn.turnId, plan.turn.revision),
          DependencyEngine(plan: plan, catalog: catalog),
          dispatched,
          deferred,
        );
      }
      return _completeOutcome(
        plan: plan,
        catalog: catalog,
        dispatched: dispatched,
        deferred: deferred,
        status: TurnOutcomeStatus.abstained,
        safeReason: 'Final verification could not be completed.',
      );
    }
    if (cancellation.isCompleted) {
      return _report(
        WorkflowAdvanceStatus.cancelled,
        await stateStore.readSnapshot(plan.turn.turnId, plan.turn.revision),
        DependencyEngine(plan: plan, catalog: catalog),
        dispatched,
        deferred,
      );
    }

    switch (proposal.decision) {
      case JudgeDecision.pass:
        return _completeOutcome(
          plan: plan,
          catalog: catalog,
          dispatched: dispatched,
          deferred: deferred,
          status: TurnOutcomeStatus.completed,
          finalText: proposal.finalText,
        );
      case JudgeDecision.abstain:
        return _completeOutcome(
          plan: plan,
          catalog: catalog,
          dispatched: dispatched,
          deferred: deferred,
          status: TurnOutcomeStatus.abstained,
          safeReason: proposal.safeReason,
        );
      case JudgeDecision.revise:
        final revisions = _judgeRevisionCounts[plan.turn.turnId] ?? 0;
        if (revisions >= maxJudgeRevisions) {
          return _completeOutcome(
            plan: plan,
            catalog: catalog,
            dispatched: dispatched,
            deferred: deferred,
            status: TurnOutcomeStatus.abstained,
            safeReason: 'The answer did not pass final verification.',
          );
        }
        return _applyJudgeRevision(
          plan: plan,
          catalog: catalog,
          snapshot: snapshot,
          taskIdsToRevise: proposal.taskIdsToRevise,
          deadline: deadline,
          locale: locale,
          dispatched: dispatched,
          deferred: deferred,
        );
    }
  }

  Future<WorkflowAdvanceReport> _applyJudgeRevision({
    required ValidatedPlan plan,
    required OperationCatalog catalog,
    required WorkflowSnapshot snapshot,
    required Set<String> taskIdsToRevise,
    required DateTime deadline,
    required String locale,
    required Set<String> dispatched,
    required Set<String> deferred,
  }) async {
    final nextTurn = ResolvedTurn(
      turnId: plan.turn.turnId,
      revision: plan.turn.revision + 1,
      mode: plan.turn.mode,
      coordinator: plan.turn.coordinator,
      allowedSites: plan.turn.allowedSites,
      permissions: plan.turn.permissions,
      policyVersion: plan.turn.policyVersion,
    );
    final provisionalPlan = ValidatedPlan(
      turn: nextTurn,
      catalogVersion: plan.catalogVersion,
      tasks: plan.tasks,
    );
    final nextCatalog = catalogProvider(provisionalPlan);
    if (!_sameTaskContracts(plan, catalog, nextCatalog)) {
      return _completeOutcome(
        plan: plan,
        catalog: catalog,
        dispatched: dispatched,
        deferred: deferred,
        status: TurnOutcomeStatus.abstained,
        safeReason: 'The workflow contract changed during final verification.',
      );
    }
    final nextPlan = ValidatedPlan(
      turn: nextTurn,
      catalogVersion: nextCatalog.version,
      tasks: plan.tasks,
    );
    late final CorrectionImpact impact;
    try {
      impact = DependencyEngine(plan: nextPlan, catalog: nextCatalog)
          .analyzeTaskRevision(
            previousSnapshot: snapshot,
            previousTurn: plan.turn,
            requestedTaskIds: taskIdsToRevise,
            currentInputVersions: snapshot.currentInputVersions,
            now: DateTime.now(),
          );
    } on ArgumentError {
      return _completeOutcome(
        plan: plan,
        catalog: catalog,
        dispatched: dispatched,
        deferred: deferred,
        status: TurnOutcomeStatus.abstained,
        safeReason: 'Final verification requested an invalid task revision.',
      );
    }
    await stateStore.startRevision(
      StartRevisionRequest(
        nextTurn: StartTurnRequest(
          plan: nextPlan,
          deadline: deadline,
          locale: locale,
          initialSnapshotSequence: 0,
        ),
        expectedTurnId: plan.turn.turnId,
        expectedPreviousRevision: plan.turn.revision,
        currentInputVersions: snapshot.currentInputVersions,
        affectedTaskIds: impact.affectedTaskIds,
        reusableResults: impact.reusableResults,
        invalidatedResultReasons: impact.rejectedResults,
      ),
    );
    _judgeRevisionCounts[plan.turn.turnId] =
        (_judgeRevisionCounts[plan.turn.turnId] ?? 0) + 1;
    return advance(nextPlan, deadline, locale: locale);
  }

  bool _sameTaskContracts(
    ValidatedPlan plan,
    OperationCatalog previous,
    OperationCatalog next,
  ) {
    for (final task in plan.tasks) {
      final oldOperation = previous.operation(task.operationId);
      final newOperation = next.operation(task.operationId);
      if (oldOperation == null ||
          newOperation == null ||
          oldOperation.contractVersion != newOperation.contractVersion ||
          oldOperation.outputType != newOperation.outputType ||
          oldOperation.locales.length != newOperation.locales.length ||
          !oldOperation.locales.containsAll(newOperation.locales) ||
          oldOperation.inputs.length != newOperation.inputs.length) {
        return false;
      }
      for (var index = 0; index < oldOperation.inputs.length; index++) {
        final oldPort = oldOperation.inputs[index];
        final newPort = newOperation.inputs[index];
        if (oldPort.name != newPort.name ||
            oldPort.type != newPort.type ||
            oldPort.required != newPort.required ||
            oldPort.privacyClass != newPort.privacyClass) {
          return false;
        }
      }
    }
    return true;
  }

  Future<WorkflowAdvanceReport> _completeOutcome({
    required ValidatedPlan plan,
    required OperationCatalog catalog,
    required Set<String> dispatched,
    required Set<String> deferred,
    required TurnOutcomeStatus status,
    String? finalText,
    String? safeReason,
  }) async {
    final outcome = TurnOutcome(
      turnId: plan.turn.turnId,
      revision: plan.turn.revision,
      status: status,
      finalText: finalText,
      safeReason: safeReason,
    );
    CompleteTurnResponse? response;
    await _serializeMutation(() async {
      final snapshot = await stateStore.readSnapshot(
        plan.turn.turnId,
        plan.turn.revision,
      );
      response = await stateStore.completeTurn(
        CompleteTurnRequest(
          expectedRevision: plan.turn.revision,
          expectedSnapshotSequence: snapshot.sequence,
          outcome: outcome,
        ),
      );
    });
    if (response!.status == CompleteTurnStatus.rejected) {
      throw StateError(
        response!.reason ?? 'Blackboard rejected turn completion.',
      );
    }
    if (response!.status == CompleteTurnStatus.completed) {
      _judgeRevisionCounts.remove(plan.turn.turnId);
    }
    final snapshot = await stateStore.readSnapshot(
      plan.turn.turnId,
      plan.turn.revision,
    );
    if (response!.status == CompleteTurnStatus.stale ||
        snapshot.outcome == null) {
      return _report(
        WorkflowAdvanceStatus.progressed,
        snapshot,
        DependencyEngine(plan: plan, catalog: catalog),
        dispatched,
        deferred,
      );
    }
    return _outcomeReport(
      snapshot,
      DependencyEngine(plan: plan, catalog: catalog),
      dispatched,
      deferred,
    );
  }

  WorkflowAdvanceReport _outcomeReport(
    WorkflowSnapshot snapshot,
    DependencyEngine engine,
    Set<String> dispatched,
    Set<String> deferred,
  ) {
    final outcome = snapshot.outcome!;
    final status = switch (outcome.status) {
      TurnOutcomeStatus.completed => WorkflowAdvanceStatus.completed,
      TurnOutcomeStatus.partial => WorkflowAdvanceStatus.partial,
      TurnOutcomeStatus.needsInput => WorkflowAdvanceStatus.needsInput,
      TurnOutcomeStatus.abstained => WorkflowAdvanceStatus.abstained,
      TurnOutcomeStatus.failed => WorkflowAdvanceStatus.failed,
      TurnOutcomeStatus.timedOut => WorkflowAdvanceStatus.timedOut,
      TurnOutcomeStatus.cancelled => WorkflowAdvanceStatus.cancelled,
    };
    return WorkflowAdvanceReport(
      status: status,
      snapshot: snapshot,
      assessment: engine.assess(snapshot),
      dispatchedTaskIds: dispatched.toList()..sort(),
      deferredTaskIds: deferred.toList()..sort(),
      outcome: outcome,
    );
  }

  Future<void> _runClaimed(
    _ClaimedTask claimed,
    ValidatedPlan plan,
    OperationCatalog turnCatalog,
    DateTime deadline,
    Completer<void> cancellation,
  ) async {
    TaskResult result;
    try {
      result =
          await Future.any<TaskResult>([
            taskRunner.run(claimed.request),
            cancellation.future.then(
              (_) => _failedResult(
                claimed,
                const TaskFailure(
                  code: TaskFailureCode.cancelled,
                  retryable: false,
                ),
              ),
            ),
          ]).timeout(
            deadline.difference(DateTime.now()),
            onTimeout: () => _failedResult(
              claimed,
              const TaskFailure(
                code: TaskFailureCode.timeout,
                retryable: false,
              ),
            ),
          );
      if (cancellation.isCompleted) return;
      final invalidReason = _validateResult(
        result,
        claimed,
        plan,
        turnCatalog,
        deadline,
      );
      if (invalidReason != null) {
        result = _failedResult(
          claimed,
          TaskFailure(
            code: TaskFailureCode.badResult,
            retryable: false,
            safeDetail: invalidReason,
          ),
        );
      }
    } on Object {
      if (cancellation.isCompleted) return;
      result = _failedResult(
        claimed,
        TaskFailure(
          code: TaskFailureCode.unavailable,
          retryable: true,
          safeDetail: 'Worker dispatch failed.',
        ),
      );
    }
    if (result.status == TaskResultStatus.failed ||
        result.status == TaskResultStatus.cancelled) {
      final failure = result.failure!;
      final retryAt =
          failure.retryable &&
              claimed.correlation.attempt < maxTaskAttempts &&
              DateTime.now().add(retryDelay).isBefore(deadline)
          ? DateTime.now().add(retryDelay)
          : null;
      await _serializeMutation(() async {
        final snapshot = await stateStore.readSnapshot(
          plan.turn.turnId,
          plan.turn.revision,
        );
        await stateStore.recordTaskFailure(
          RecordTaskFailureRequest(
            expectedRevision: plan.turn.revision,
            expectedSnapshotSequence: snapshot.sequence,
            correlation: claimed.correlation,
            failure: failure,
            retryAt: retryAt,
          ),
        );
      });
      return;
    }
    await _serializeMutation(() async {
      final snapshot = await stateStore.readSnapshot(
        plan.turn.turnId,
        plan.turn.revision,
      );
      await stateStore.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: plan.turn.revision,
          expectedSnapshotSequence: snapshot.sequence,
          result: result,
        ),
      );
    });
  }

  String? _validateResult(
    TaskResult result,
    _ClaimedTask claimed,
    ValidatedPlan plan,
    OperationCatalog turnCatalog,
    DateTime deadline,
  ) {
    final expected = claimed.correlation;
    final actual = result.correlation;
    if (actual.turnId != expected.turnId ||
        actual.revision != expected.revision ||
        actual.taskId != expected.taskId ||
        actual.invocationId != expected.invocationId ||
        actual.requestId != expected.requestId ||
        actual.attempt != expected.attempt ||
        actual.operationId != expected.operationId ||
        actual.implementationId != expected.implementationId ||
        actual.site != expected.site ||
        actual.inputDigest != expected.inputDigest ||
        actual.contractVersion != expected.contractVersion ||
        actual.policyVersion != expected.policyVersion) {
      return 'Result correlation does not match the claimed attempt.';
    }
    if (result.status != TaskResultStatus.failed &&
        result.status != TaskResultStatus.cancelled &&
        result.producedAt.isAfter(deadline)) {
      return 'Result arrived after the turn deadline.';
    }
    final task = plan.tasks.where((task) => task.id == expected.taskId).first;
    final operation = turnCatalog.operation(task.operationId);
    if (operation == null ||
        (result.payload != null &&
            result.payload!.type != operation.outputType)) {
      return 'Result payload type does not match the operation contract.';
    }
    if (result.implementationVersion !=
        claimed.implementation.implementationVersion) {
      return 'Result implementation version does not match the selected worker.';
    }
    final requestReads = _readSignatures(claimed.request.reads);
    final resultReads = _readSignatures(result.reads);
    if (requestReads.length != claimed.request.reads.length ||
        resultReads.length != result.reads.length ||
        requestReads.length != resultReads.length ||
        !requestReads.containsAll(resultReads)) {
      return 'Result consumed-input versions do not match the dispatched request.';
    }
    return null;
  }

  String? _validateResolvedInputs(
    ValidatedTask task,
    ResolvedTaskInputs inputs,
    OperationCatalog turnCatalog,
  ) {
    final operation = turnCatalog.operation(task.operationId);
    if (operation == null) return 'Operation contract is unavailable.';
    final ports = {for (final port in operation.inputs) port.name: port};
    if (inputs.values.keys.any((name) => !ports.containsKey(name))) {
      return 'Input resolver supplied an undeclared input.';
    }
    for (final port in operation.inputs) {
      final binding = task.inputs[port.name];
      final value = inputs.values[port.name];
      if (binding == null) return 'Validated plan is missing an input binding.';
      if (binding.sourceKind == InputSourceKind.absentOptional) {
        if (value != null) {
          return 'An explicitly absent optional input was supplied.';
        }
        continue;
      }
      if (value == null) {
        if (port.required) return 'A required resolved input is missing.';
        continue;
      }
      if (value.type != port.type) {
        return 'Resolved input type does not match its port.';
      }
    }
    final requiredReads = task.inputs.values
        .where(
          (binding) => binding.sourceKind != InputSourceKind.absentOptional,
        )
        .length;
    final distinctReadKeys = inputs.reads.map((read) => read.key).toSet();
    if (inputs.reads.length < requiredReads ||
        distinctReadKeys.length != inputs.reads.length ||
        inputs.reads.any(
          (read) => read.key.isEmpty || read.digest.isEmpty || read.version < 1,
        )) {
      return 'Resolved input provenance is incomplete or duplicated.';
    }
    return null;
  }

  TaskResult _failedResult(_ClaimedTask task, TaskFailure failure) =>
      TaskResult(
        correlation: task.correlation,
        status: TaskResultStatus.failed,
        reads: task.request.reads,
        failure: failure,
        producedAt: DateTime.now(),
        implementationVersion: task.implementation.implementationVersion,
      );

  Set<String> _readSignatures(List<ConsumedInputVersion> reads) => {
    for (final read in reads)
      '${read.key}\u0000${read.version}\u0000${read.digest}',
  };

  Future<void> _serializeMutation(Future<void> Function() mutation) {
    final completion = Completer<void>();
    _mutationQueue = _mutationQueue.then((_) async {
      try {
        await mutation();
        completion.complete();
      } on Object catch (error, stackTrace) {
        completion.completeError(error, stackTrace);
      }
    });
    return completion.future;
  }

  WorkflowAdvanceReport _report(
    WorkflowAdvanceStatus status,
    WorkflowSnapshot snapshot,
    DependencyEngine engine,
    Set<String> dispatched,
    Set<String> deferred,
  ) => WorkflowAdvanceReport(
    status: status,
    snapshot: snapshot,
    assessment: engine.assess(snapshot),
    dispatchedTaskIds: dispatched.toList()..sort(),
    deferredTaskIds: deferred.toList()..sort(),
    outcome: snapshot.outcome,
  );

  String _turnKey(String turnId, int revision) => '$turnId@$revision';
}

class _ClaimedTask {
  const _ClaimedTask({
    required this.taskId,
    required this.correlation,
    required this.implementation,
    required this.request,
  });

  final String taskId;
  final TaskCorrelation correlation;
  final ImplementationDescriptor implementation;
  final TaskRequest request;
}
