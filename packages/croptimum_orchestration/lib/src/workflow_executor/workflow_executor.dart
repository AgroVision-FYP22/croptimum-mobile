import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../dependency_engine/dependency_engine.dart';
import 'constants.dart';

abstract interface class TaskPlacementCoordinator {
  Future<TaskPlacementDecision> place(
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

abstract interface class RequestIdentityGenerator {
  String createId();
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
    required this.plan,
    required this.snapshot,
    required this.assessment,
    required List<String> dispatchedTaskIds,
    required List<String> deferredTaskIds,
    this.outcome,
  }) : dispatchedTaskIds = List.unmodifiable(dispatchedTaskIds),
       deferredTaskIds = List.unmodifiable(deferredTaskIds);

  final WorkflowAdvanceStatus status;

  /// Plan of the revision this report describes. A Judge `REVISE` opens a new
  /// revision during one advance, so callers must resume (`advance`) and cancel
  /// with this plan, not the plan they started with.
  final ValidatedPlan plan;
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

  /// One cancellation signal per turn (not per revision): a Judge `REVISE`
  /// re-run is the same turn and must observe a cancellation requested against
  /// an earlier revision.
  final Map<String, Completer<void>> _cancellations = {};

  /// Revisions with an `advance` call currently running, per turn.
  final Map<String, Set<int>> _activeAdvances = {};

  /// Head (active) revision per turn, as last opened through this executor.
  final Map<String, int> _activeRevisions = {};
  final Map<String, int> _judgeRevisionCounts = {};
  Future<void> _mutationQueue = Future<void>.value();

  Future<WorkflowAdvanceReport> start(StartTurnRequest request) async {
    final startCatalog = catalogProvider(request.plan);
    DependencyEngine(plan: request.plan, catalog: startCatalog);
    await stateStore.start(request);
    _activeRevisions[request.plan.turn.turnId] = request.plan.turn.revision;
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
    _activeRevisions[nextPlan.turn.turnId] = nextPlan.turn.revision;
    _judgeRevisionCounts[nextPlan.turn.turnId] = 0;
    return advance(request.plan, request.deadline, locale: request.locale);
  }

  /// Dispatches ready work event-driven: every ready task is claimed and
  /// started as soon as its prerequisites are accepted, without waiting for
  /// unrelated in-flight siblings. Retryable failures are re-attempted inside
  /// the same call once their `retryAt` passes (bounded by [deadline] and
  /// `maxTaskAttempts`). The call returns when nothing is in flight and
  /// nothing more is dispatchable, or on a terminal/cancelled/deadline state.
  ///
  /// Calls are serialized per turn revision and remain phone-owned for the
  /// turn lifetime. A Judge `REVISE` may open later revisions inside this call;
  /// the returned report's `plan` identifies the revision it describes.
  ///
  /// Runtime failures (`Exception`) from the placement, input and finalizer
  /// ports are treated as transient and leave the task `waiting`. Programming
  /// errors (`Error`: `StateError`, `ArgumentError`, `TypeError`...) propagate
  /// to the caller after in-flight attempts have settled.
  Future<WorkflowAdvanceReport> advance(
    ValidatedPlan plan,
    DateTime deadline, {
    String locale = 'en',
  }) async {
    final turnId = plan.turn.turnId;
    final revision = plan.turn.revision;
    final turnCatalog = catalogProvider(plan);
    final dependencyEngine = DependencyEngine(plan: plan, catalog: turnCatalog);
    final running = _activeAdvances.putIfAbsent(turnId, () => <int>{});
    if (!running.add(revision)) {
      throw StateError('An advance is already active for this turn revision.');
    }
    // The outermost advance owns the per-turn cancellation signal; a nested
    // Judge-revision advance shares it.
    final ownsCancellation = running.length == 1;
    final cancellation = _cancellations.putIfAbsent(
      turnId,
      Completer<void>.new,
    );
    final known = _activeRevisions[turnId];
    if (known == null || known < revision) _activeRevisions[turnId] = revision;
    try {
      return await _drive(
        _AdvanceRun(
          plan: plan,
          catalog: turnCatalog,
          engine: dependencyEngine,
          deadline: deadline,
          locale: locale,
          cancellation: cancellation,
        ),
      );
    } finally {
      running.remove(revision);
      if (running.isEmpty) _activeAdvances.remove(turnId);
      if (ownsCancellation) _cancellations.remove(turnId);
    }
  }

  /// Cancels the whole turn. [CancelTurnRequest.revision] may name any
  /// revision up to the active one: cancellation is per turn, and the store is
  /// asked to cancel the ACTIVE head revision (a Judge `REVISE` re-run may have
  /// opened a newer revision than the caller knows about).
  Future<WorkflowSnapshot> cancel(CancelTurnRequest request) async {
    final turnId = request.turnId;
    final cancellation = _cancellations.putIfAbsent(
      turnId,
      Completer<void>.new,
    );
    if (!cancellation.isCompleted) cancellation.complete();
    final active = _activeRevisions[turnId];
    final target = active != null && request.revision <= active
        ? active
        : request.revision;
    try {
      return await stateStore.cancelTurn(
        CancelTurnRequest(turnId: turnId, revision: target),
      );
    } finally {
      if (!_activeAdvances.containsKey(turnId)) _cancellations.remove(turnId);
      _judgeRevisionCounts.remove(turnId);
      _activeRevisions.remove(turnId);
    }
  }

  Future<WorkflowAdvanceReport> _drive(_AdvanceRun run) async {
    try {
      while (true) {
        if (run.cancellation.isCompleted) return await _cancelledReport(run);
        run.rethrowFatal();
        // Attempts that settle while this iteration is dispatching make the
        // assessment stale; the counter tells us to reassess instead of waiting.
        final settledBefore = run.settledAttempts;
        final snapshot = await _read(run);
        if (snapshot.outcome != null) {
          await run.settleInFlight();
          return _outcomeReport(
            snapshot,
            run.engine,
            run.dispatched,
            run.deferred,
          );
        }
        final assessment = run.engine.assess(snapshot);
        final records = {for (final r in snapshot.tasks) r.taskId: r};
        final now = DateTime.now();
        final candidates = assessment.readyTaskIds
            .where((taskId) {
              if (run.deferred.contains(taskId)) return false;
              final retryAt = records[taskId]!.retryAt;
              return retryAt == null || !retryAt.isAfter(now);
            })
            .toList(growable: false);

        var touched = false;
        for (final taskId in candidates) {
          if (run.cancellation.isCompleted || run.fatalError != null) break;
          touched = true;
          final claimed = await _prepareAndClaim(run, taskId);
          if (claimed == null) continue;
          run.dispatched.add(taskId);
          run.launch(
            claimed,
            _runClaimed(
              claimed,
              run.plan,
              run.catalog,
              run.deadline,
              run.cancellation,
            ),
          );
        }
        if (run.cancellation.isCompleted || run.fatalError != null) continue;

        if (run.settledAttempts != settledBefore) continue;
        if (run.inFlight.isNotEmpty) {
          await run.waitForEvent(
            wakeAt: _earliestRetry(assessment, records, run, now),
          );
          continue;
        }
        // Deferrals and instantly-settling attempts changed state; reassess.
        if (touched) continue;

        // Quiescent: nothing dispatchable now and nothing in flight.
        final retryAt = _earliestRetry(assessment, records, run, now);
        if (assessment.isTerminal && assessment.blockedTasks.isNotEmpty) {
          // Dependents of a settled failure must be recorded as `blocked` so
          // the Blackboard sees the workflow as fully settled; otherwise
          // completeTurn would reject it as having unsettled tasks.
          for (final blocked in assessment.blockedTasks) {
            await _deferTask(
              run,
              blocked.taskId,
              TaskState.blocked,
              blocked.reason,
              track: false,
            );
          }
          continue;
        }
        if (assessment.isTerminal && finalizer != null) {
          return await _finalize(
            run: run,
            snapshot: snapshot,
            assessment: assessment,
          );
        }
        if (retryAt != null) {
          // A retryable failure is pending: wait for its retry time
          // (interruptible by cancellation, bounded by the deadline).
          await run.waitForEvent(wakeAt: retryAt);
          continue;
        }
        return WorkflowAdvanceReport(
          status: assessment.isTerminal
              ? WorkflowAdvanceStatus.readyToFinalize
              : run.dispatched.isEmpty
              ? WorkflowAdvanceStatus.waiting
              : WorkflowAdvanceStatus.progressed,
          plan: run.plan,
          snapshot: snapshot,
          assessment: assessment,
          dispatchedTaskIds: run.dispatched.toList()..sort(),
          deferredTaskIds: run.deferred.toList()..sort(),
        );
      }
    } catch (_) {
      // Let started attempts record their outcome before the error escapes so
      // no task is left `dispatching` behind a thrown exception.
      await run.settleInFlight();
      rethrow;
    }
  }

  /// Earliest pending retry among ready, non-deferred tasks that is still
  /// before the deadline; `null` when no retry is pending.
  DateTime? _earliestRetry(
    DependencyAssessment assessment,
    Map<String, TaskRecordSnapshot> records,
    _AdvanceRun run,
    DateTime now,
  ) {
    DateTime? earliest;
    for (final taskId in assessment.readyTaskIds) {
      if (run.deferred.contains(taskId)) continue;
      final retryAt = records[taskId]?.retryAt;
      if (retryAt == null ||
          !retryAt.isAfter(now) ||
          !retryAt.isBefore(run.deadline)) {
        continue;
      }
      if (earliest == null || retryAt.isBefore(earliest)) earliest = retryAt;
    }
    return earliest;
  }

  Future<WorkflowSnapshot> _read(_AdvanceRun run) =>
      stateStore.readSnapshot(run.plan.turn.turnId, run.plan.turn.revision);

  Future<WorkflowAdvanceReport> _cancelledReport(_AdvanceRun run) async {
    await run.settleInFlight();
    var snapshot = await _read(run);
    if (snapshot.outcome == null) {
      // The cancel request may have targeted an earlier revision before this
      // one opened; settle this revision in the store as well.
      snapshot = await stateStore.cancelTurn(
        CancelTurnRequest(
          turnId: run.plan.turn.turnId,
          revision: run.plan.turn.revision,
        ),
      );
    }
    return _report(
      WorkflowAdvanceStatus.cancelled,
      snapshot,
      run.engine,
      run.dispatched,
      run.deferred,
    );
  }

  /// Placement, input resolution and claiming for one ready task. Returns the
  /// claimed attempt, or `null` when the task was deferred/settled instead.
  Future<_ClaimedTask?> _prepareAndClaim(_AdvanceRun run, String taskId) async {
    final plan = run.plan;
    if (DateTime.now().isAfter(run.deadline)) {
      await _deferTask(
        run,
        taskId,
        TaskState.timedOut,
        'Turn deadline expired before dispatch.',
      );
      return null;
    }
    final current = await _read(run);
    if (!run.engine.assess(current).readyTaskIds.contains(taskId)) return null;
    final task = plan.tasks.firstWhere((candidate) => candidate.id == taskId);
    final currentRecord = current.tasks.firstWhere(
      (record) => record.taskId == taskId,
    );
    if (currentRecord.attemptCount >= maxTaskAttempts) {
      await _deferTask(
        run,
        taskId,
        TaskState.failed,
        'Task attempt limit reached.',
      );
      return null;
    }
    TaskPlacementDecision decision;
    try {
      decision = await _boundedByDeadline(run, placement.place(task, current));
    } on Exception {
      if (await _settleIfStale(run, taskId)) return null;
      await _deferTask(
        run,
        taskId,
        TaskState.waiting,
        'Placement could not be evaluated; retry when conditions change.',
      );
      return null;
    }
    if (decision.status != PlacementStatus.selected) {
      await _deferTask(
        run,
        taskId,
        decision.status == PlacementStatus.wait
            ? TaskState.waiting
            : TaskState.failed,
        decision.reason!,
      );
      return null;
    }
    ImplementationDescriptor? implementation;
    try {
      implementation = await _boundedByDeadline(
        run,
        placement.implementation(decision.implementationId!),
      );
    } on Exception {
      if (await _settleIfStale(run, taskId)) return null;
      await _deferTask(
        run,
        taskId,
        TaskState.waiting,
        'Selected implementation is temporarily unavailable.',
      );
      return null;
    }
    // Placement may finish after the turn deadline; do not go on to dispatch.
    if (await _settleIfStale(run, taskId)) return null;
    final operation = run.catalog.operation(task.operationId);
    if (implementation == null ||
        operation == null ||
        implementation.implementationId != decision.implementationId ||
        implementation.site != decision.site ||
        implementation.operationId != task.operationId ||
        implementation.contractVersion != operation.contractVersion ||
        (operation.locales.isNotEmpty &&
            !operation.locales.contains(run.locale)) ||
        (implementation.supportedLocales.isNotEmpty &&
            !implementation.supportedLocales.contains(run.locale)) ||
        !plan.turn.allowedSites.contains(implementation.site)) {
      await _deferTask(
        run,
        taskId,
        TaskState.failed,
        'Selected implementation does not match task policy.',
      );
      return null;
    }
    late final ResolvedTaskInputs inputs;
    try {
      inputs = await _boundedByDeadline(
        run,
        inputResolver.resolve(
          task: task,
          snapshot: current,
          implementation: implementation,
        ),
      );
    } on Exception {
      if (await _settleIfStale(run, taskId)) return null;
      await _deferTask(
        run,
        taskId,
        TaskState.waiting,
        'Task inputs are temporarily unavailable.',
      );
      return null;
    }
    final inputError = _validateResolvedInputs(task, inputs, run.catalog);
    if (inputError != null) {
      await _deferTask(run, taskId, TaskState.failed, inputError);
      return null;
    }
    // The deadline or a cancellation may also have passed while the inputs were
    // resolved, so no worker starts for an expired or cancelled turn.
    if (await _settleIfStale(run, taskId)) return null;
    final requestId = identityGenerator.createId();
    final invocationId = identityGenerator.createId();
    if (requestId.isEmpty ||
        invocationId.isEmpty ||
        requestId == invocationId) {
      throw StateError('Identity generator returned an empty identifier.');
    }

    // Claim against the freshest sequence: other attempts commit concurrently,
    // and the Blackboard still validates the input versions at claim time.
    final impl = implementation;
    var expiredAtClaim = false;
    final claimed = await _serializeMutation<_ClaimedTask?>(() async {
      // Last check before claiming: waiting for the mutation lock can also
      // outlast the deadline.
      if (DateTime.now().isAfter(run.deadline)) {
        expiredAtClaim = true;
        return null;
      }
      final fresh = await _read(run);
      if (fresh.outcome != null ||
          run.cancellation.isCompleted ||
          !run.engine.assess(fresh).readyTaskIds.contains(taskId)) {
        return null;
      }
      final freshRecord = fresh.tasks.firstWhere(
        (record) => record.taskId == taskId,
      );
      final correlation = TaskCorrelation(
        turnId: plan.turn.turnId,
        revision: plan.turn.revision,
        taskId: taskId,
        invocationId: invocationId,
        requestId: requestId,
        attempt: freshRecord.attemptCount + 1,
        operationId: task.operationId,
        implementationId: impl.implementationId,
        site: impl.site,
        inputDigest: inputs.digest,
        contractVersion: impl.contractVersion,
        policyVersion: plan.turn.policyVersion,
      );
      final claim = await stateStore.claimTaskAttempt(
        ClaimTaskAttemptRequest(
          expectedRevision: plan.turn.revision,
          expectedSnapshotSequence: fresh.sequence,
          correlation: correlation,
          inputs: inputs.reads,
        ),
      );
      if (claim.status != ClaimTaskAttemptStatus.claimed) {
        // Not claimable now (for example the store's retry time has not been
        // reached). Do not spin on it within this advance.
        run.deferred.add(taskId);
        return null;
      }
      return _ClaimedTask(
        taskId: taskId,
        correlation: correlation,
        implementation: impl,
        request: TaskInvocation(
          correlation: correlation,
          inputs: inputs.values,
          reads: inputs.reads,
          deadline: run.deadline,
          locale: run.locale,
          cancellation: run.cancellation.future,
        ),
      );
    });
    if (expiredAtClaim) {
      await _settleIfStale(run, taskId);
    }
    return claimed;
  }

  /// Bounds a preparation step by the time left to the turn deadline. A step
  /// that overruns surfaces as a [TimeoutException] (an [Exception]); the
  /// callers then settle the task as timed out.
  Future<T> _boundedByDeadline<T>(_AdvanceRun run, Future<T> step) {
    final remaining = run.deadline.difference(DateTime.now());
    return step.timeout(remaining.isNegative ? Duration.zero : remaining);
  }

  /// Returns `true` (after settling the task) when the turn was cancelled or
  /// its deadline passed during preparation, so the caller must not dispatch.
  Future<bool> _settleIfStale(_AdvanceRun run, String taskId) async {
    if (run.cancellation.isCompleted) {
      run.deferred.add(taskId);
      return true;
    }
    if (DateTime.now().isAfter(run.deadline)) {
      await _deferTask(
        run,
        taskId,
        TaskState.timedOut,
        'Turn deadline expired before dispatch.',
      );
      return true;
    }
    return false;
  }

  Future<void> _deferTask(
    _AdvanceRun run,
    String taskId,
    TaskState state,
    String reason, {
    bool track = true,
  }) async {
    if (track) run.deferred.add(taskId);
    await _serializeMutation<void>(() async {
      final latest = await _read(run);
      await stateStore.deferTask(
        DeferTaskRequest(
          turnId: run.plan.turn.turnId,
          expectedRevision: run.plan.turn.revision,
          expectedSnapshotSequence: latest.sequence,
          taskId: taskId,
          state: state,
          reason: reason,
        ),
      );
    });
  }

  Future<WorkflowAdvanceReport> _finalize({
    required _AdvanceRun run,
    required WorkflowSnapshot snapshot,
    required DependencyAssessment assessment,
  }) async {
    final cancellation = run.cancellation;
    if (cancellation.isCompleted) return _cancelledReport(run);
    if (DateTime.now().isAfter(run.deadline)) {
      return _completeOutcome(
        run: run,
        status: TurnOutcomeStatus.timedOut,
        safeReason: 'The turn deadline expired before final verification.',
      );
    }
    final finalizerPort = finalizer;
    if (finalizerPort == null) {
      return _report(
        WorkflowAdvanceStatus.readyToFinalize,
        snapshot,
        run.engine,
        run.dispatched,
        run.deferred,
      );
    }
    late final FinalizationProposal proposal;
    try {
      proposal =
          await Future.any<FinalizationProposal>([
            finalizerPort.synthesizeAndJudge(
              snapshot: snapshot,
              gaps: assessment.settledGaps,
              locale: run.locale,
              deadline: run.deadline,
              cancellation: cancellation.future,
            ),
            cancellation.future.then(
              (_) => FinalizationProposal(
                decision: JudgeDecision.abstain,
                safeReason: 'Turn cancelled.',
              ),
            ),
          ]).timeout(
            run.deadline.difference(DateTime.now()),
            onTimeout: () => FinalizationProposal(
              decision: JudgeDecision.abstain,
              safeReason: 'Final verification exceeded the turn deadline.',
            ),
          );
    } on Exception {
      // Runtime failure of the finalizer: abstain. Programming errors
      // (`Error`) are not caught here and propagate.
      if (cancellation.isCompleted) return _cancelledReport(run);
      return _completeOutcome(
        run: run,
        status: TurnOutcomeStatus.abstained,
        safeReason: 'Final verification could not be completed.',
      );
    }
    if (cancellation.isCompleted) return _cancelledReport(run);

    switch (proposal.decision) {
      case JudgeDecision.pass:
        return _completeOutcome(
          run: run,
          status: TurnOutcomeStatus.completed,
          finalText: proposal.finalText,
        );
      case JudgeDecision.abstain:
        return _completeOutcome(
          run: run,
          status: TurnOutcomeStatus.abstained,
          safeReason: proposal.safeReason,
        );
      case JudgeDecision.revise:
        final revisions = _judgeRevisionCounts[run.plan.turn.turnId] ?? 0;
        if (revisions >= maxJudgeRevisions) {
          return _completeOutcome(
            run: run,
            status: TurnOutcomeStatus.abstained,
            safeReason: 'The answer did not pass final verification.',
          );
        }
        return _applyJudgeRevision(
          run: run,
          snapshot: snapshot,
          taskIdsToRevise: proposal.taskIdsToRevise,
        );
    }
  }

  Future<WorkflowAdvanceReport> _applyJudgeRevision({
    required _AdvanceRun run,
    required WorkflowSnapshot snapshot,
    required Set<String> taskIdsToRevise,
  }) async {
    final plan = run.plan;
    // Only unknown task IDs map to the "invalid task revision" abstain; any
    // other inconsistency below is a contract violation and propagates.
    final knownTaskIds = {for (final task in plan.tasks) task.id};
    if (!knownTaskIds.containsAll(taskIdsToRevise)) {
      return _completeOutcome(
        run: run,
        status: TurnOutcomeStatus.abstained,
        safeReason: 'Final verification requested an invalid task revision.',
      );
    }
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
    if (!_sameTaskContracts(plan, run.catalog, nextCatalog)) {
      return _completeOutcome(
        run: run,
        status: TurnOutcomeStatus.abstained,
        safeReason: 'The workflow contract changed during final verification.',
      );
    }
    final nextPlan = ValidatedPlan(
      turn: nextTurn,
      catalogVersion: nextCatalog.version,
      tasks: plan.tasks,
    );
    final impact = DependencyEngine(plan: nextPlan, catalog: nextCatalog)
        .analyzeTaskRevision(
          previousSnapshot: snapshot,
          previousTurn: plan.turn,
          requestedTaskIds: taskIdsToRevise,
          currentInputVersions: snapshot.currentInputVersions,
          now: DateTime.now(),
        );
    await stateStore.startRevision(
      StartRevisionRequest(
        nextTurn: StartTurnRequest(
          plan: nextPlan,
          deadline: run.deadline,
          locale: run.locale,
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
    _activeRevisions[plan.turn.turnId] = nextTurn.revision;
    _judgeRevisionCounts[plan.turn.turnId] =
        (_judgeRevisionCounts[plan.turn.turnId] ?? 0) + 1;
    // The nested advance shares this turn's cancellation signal. If a cancel
    // arrived while the revision was opening, it settles the new revision.
    return advance(nextPlan, run.deadline, locale: run.locale);
  }

  Future<WorkflowAdvanceReport> _completeOutcome({
    required _AdvanceRun run,
    required TurnOutcomeStatus status,
    String? finalText,
    String? safeReason,
  }) async {
    final plan = run.plan;
    final outcome = TurnOutcome(
      turnId: plan.turn.turnId,
      revision: plan.turn.revision,
      status: status,
      finalText: finalText,
      safeReason: safeReason,
    );
    final response = await _serializeMutation<CompleteTurnResponse>(() async {
      final snapshot = await _read(run);
      return stateStore.completeTurn(
        CompleteTurnRequest(
          expectedRevision: plan.turn.revision,
          expectedSnapshotSequence: snapshot.sequence,
          outcome: outcome,
        ),
      );
    });
    if (response.status == CompleteTurnStatus.rejected) {
      throw StateError(
        response.reason ?? 'Blackboard rejected turn completion.',
      );
    }
    if (response.status == CompleteTurnStatus.completed) {
      _judgeRevisionCounts.remove(plan.turn.turnId);
    }
    final snapshot = await _read(run);
    if (response.status == CompleteTurnStatus.stale ||
        snapshot.outcome == null) {
      return _report(
        WorkflowAdvanceStatus.progressed,
        snapshot,
        run.engine,
        run.dispatched,
        run.deferred,
      );
    }
    return _outcomeReport(snapshot, run.engine, run.dispatched, run.deferred);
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
      plan: engine.plan,
      snapshot: snapshot,
      assessment: engine.assess(snapshot),
      dispatchedTaskIds: dispatched.toList()..sort(),
      deferredTaskIds: deferred.toList()..sort(),
      outcome: outcome,
    );
  }

  /// True when a newer revision has been opened for this turn, or the turn has
  /// already finished, so this attempt's result is no longer this run's work.
  Future<bool> _isSuperseded(ValidatedPlan plan) async {
    final active = _activeRevisions[plan.turn.turnId];
    if (active != null && active > plan.turn.revision) return true;
    final snapshot = await stateStore.readSnapshot(
      plan.turn.turnId,
      plan.turn.revision,
    );
    return snapshot.outcome != null;
  }

  Future<void> _runClaimed(
    _ClaimedTask claimed,
    ValidatedPlan plan,
    OperationCatalog turnCatalog,
    DateTime deadline,
    Completer<void> cancellation,
  ) async {
    TaskOutcome result;
    try {
      result =
          await Future.any<TaskOutcome>([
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
      // The executor's own receive time, not the worker-supplied
      // `producedAt`, decides whether the result beat the deadline.
      final receivedAt = DateTime.now();
      if (cancellation.isCompleted) return;
      final invalidReason = _validateResult(
        result,
        claimed,
        plan,
        turnCatalog,
        deadline,
        receivedAt,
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
    } on Exception {
      // Runtime failure of the worker boundary: transient, retry-eligible.
      if (cancellation.isCompleted) return;
      result = _failedResult(
        claimed,
        const TaskFailure(
          code: TaskFailureCode.unavailable,
          retryable: true,
          safeDetail: 'Worker dispatch failed.',
        ),
      );
    } on Error catch (error, stackTrace) {
      // A programming error is not a transient worker fault: settle the
      // attempt as a permanent failure, then let the error escape.
      if (!cancellation.isCompleted) {
        await _recordFailure(
          plan,
          claimed,
          const TaskFailure(
            code: TaskFailureCode.badResult,
            retryable: false,
            safeDetail: 'Worker raised an internal error.',
          ),
          null,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (result.status == TaskResultStatus.failed ||
        result.status == TaskResultStatus.cancelled) {
      final failure = result.failure!;
      final now = DateTime.now();
      final retryAfter = failure.retryAfter;
      final delay = retryAfter != null && retryAfter > retryDelay
          ? retryAfter
          : retryDelay;
      final candidate = now.add(delay);
      final retryAt =
          failure.retryable &&
              claimed.correlation.attempt < maxTaskAttempts &&
              candidate.isBefore(deadline)
          ? candidate
          : null;
      await _recordFailure(plan, claimed, failure, retryAt);
      return;
    }
    await _commitResult(plan, claimed, result, cancellation);
  }

  Future<void> _commitResult(
    ValidatedPlan plan,
    _ClaimedTask claimed,
    TaskOutcome result,
    Completer<void> cancellation,
  ) async {
    Future<CommitTaskResultResponse> commitOnce() =>
        _serializeMutation<CommitTaskResultResponse>(() async {
          final snapshot = await stateStore.readSnapshot(
            plan.turn.turnId,
            plan.turn.revision,
          );
          return stateStore.commitTaskResult(
            CommitTaskResultRequest(
              expectedRevision: plan.turn.revision,
              expectedSnapshotSequence: snapshot.sequence,
              result: result,
            ),
          );
        });

    var response = await commitOnce();
    if (response.status == CommitTaskResultStatus.stale) {
      if (cancellation.isCompleted || await _isSuperseded(plan)) return;
      // Head revision, still open: the sequence moved under us. Re-read and
      // retry exactly once.
      response = await commitOnce();
      if (response.status == CommitTaskResultStatus.stale &&
          (cancellation.isCompleted || await _isSuperseded(plan))) {
        return;
      }
    }
    switch (response.status) {
      case CommitTaskResultStatus.accepted:
      case CommitTaskResultStatus.duplicate:
        return;
      case CommitTaskResultStatus.stale:
      case CommitTaskResultStatus.rejected:
        // Settle the attempt so it cannot stay `dispatching` forever.
        await _recordFailure(
          plan,
          claimed,
          TaskFailure(
            code: TaskFailureCode.badResult,
            retryable: false,
            safeDetail:
                'The Blackboard did not accept the task result: '
                '${response.reason ?? response.status.name}.',
          ),
          null,
        );
    }
  }

  /// Records a failed attempt and verifies the record left the in-flight
  /// state; a record that stays `dispatching`/`running` would otherwise make
  /// the turn look terminal (or never settle) and break completion.
  Future<void> _recordFailure(
    ValidatedPlan plan,
    _ClaimedTask claimed,
    TaskFailure failure,
    DateTime? retryAt,
  ) async {
    final updated = await _serializeMutation<WorkflowSnapshot>(() async {
      final snapshot = await stateStore.readSnapshot(
        plan.turn.turnId,
        plan.turn.revision,
      );
      return stateStore.recordTaskFailure(
        RecordTaskFailureRequest(
          expectedRevision: plan.turn.revision,
          expectedSnapshotSequence: snapshot.sequence,
          correlation: claimed.correlation,
          failure: failure,
          retryAt: retryAt,
        ),
      );
    });
    if (updated.outcome != null) return;
    final active = _activeRevisions[plan.turn.turnId];
    if (active != null && active > plan.turn.revision) return;
    final record = updated.tasks.firstWhere(
      (task) => task.taskId == claimed.taskId,
    );
    if (record.activeAttempt?.invocationId ==
        claimed.correlation.invocationId) {
      throw StateError(
        'recordTaskFailure left task "${claimed.taskId}" in flight '
        '(${record.state.name}); the Blackboard did not settle the attempt.',
      );
    }
  }

  String? _validateResult(
    TaskOutcome result,
    _ClaimedTask claimed,
    ValidatedPlan plan,
    OperationCatalog turnCatalog,
    DateTime deadline,
    DateTime receivedAt,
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
        receivedAt.isAfter(deadline)) {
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

  TaskOutcome _failedResult(_ClaimedTask task, TaskFailure failure) =>
      TaskOutcome(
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

  /// Runs [mutation] after all earlier mutations finished, so Blackboard
  /// snapshot sequences read inside it are not invalidated by our own writes.
  Future<T> _serializeMutation<T>(Future<T> Function() mutation) {
    final completion = Completer<T>();
    _mutationQueue = _mutationQueue.then((_) async {
      try {
        completion.complete(await mutation());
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
    plan: engine.plan,
    snapshot: snapshot,
    assessment: engine.assess(snapshot),
    dispatchedTaskIds: dispatched.toList()..sort(),
    deferredTaskIds: deferred.toList()..sort(),
    outcome: snapshot.outcome,
  );
}

/// Mutable state of one `advance` call: the event-driven dispatch loop's
/// in-flight attempts and bookkeeping.
class _AdvanceRun {
  _AdvanceRun({
    required this.plan,
    required this.catalog,
    required this.engine,
    required this.deadline,
    required this.locale,
    required this.cancellation,
  });

  final ValidatedPlan plan;
  final OperationCatalog catalog;
  final DependencyEngine engine;
  final DateTime deadline;
  final String locale;
  final Completer<void> cancellation;
  final Set<String> dispatched = {};
  final Set<String> deferred = {};

  /// Attempt futures keyed by task ID. They never complete with an error:
  /// failures are captured in [fatalError] and rethrown by the loop.
  final Map<String, Future<void>> inFlight = {};
  Object? fatalError;
  StackTrace? fatalStackTrace;

  /// Number of attempts that have settled so far in this run.
  int settledAttempts = 0;

  void launch(_ClaimedTask claimed, Future<void> attempt) {
    inFlight[claimed.taskId] = attempt
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            fatalError ??= error;
            fatalStackTrace ??= stackTrace;
          },
        )
        .whenComplete(() {
          // Block body: returning the removed Future would make whenComplete
          // wait on itself.
          inFlight.remove(claimed.taskId);
          settledAttempts++;
        });
  }

  void rethrowFatal() {
    final error = fatalError;
    if (error != null) Error.throwWithStackTrace(error, fatalStackTrace!);
  }

  Future<void> settleInFlight() async {
    while (inFlight.isNotEmpty) {
      await Future.wait(inFlight.values.toList());
    }
  }

  /// Completes when any attempt settles, the turn is cancelled, or [wakeAt]
  /// (a pending retry, bounded by the deadline) is reached.
  Future<void> waitForEvent({DateTime? wakeAt}) async {
    final wake = Completer<void>();
    Timer? timer;
    if (wakeAt != null) {
      final until = wakeAt.isBefore(deadline) ? wakeAt : deadline;
      final delay = until.difference(DateTime.now());
      timer = Timer(delay.isNegative ? Duration.zero : delay, () {
        if (!wake.isCompleted) wake.complete();
      });
    }
    try {
      await Future.any<void>([
        ...inFlight.values,
        cancellation.future,
        wake.future,
      ]);
    } finally {
      timer?.cancel();
    }
  }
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
  final TaskInvocation request;
}
