import 'dart:async';

import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';

import 'simulator_prompts.dart';

const simulatorMemoryBudgetBytes = 2 * 1024 * 1024 * 1024;

enum SimulatorPhase {
  idle,
  running,
  waiting,
  completed,
  abstained,
  failed,
  cancelled,
}

/// Maps every executor advance status to a simulator phase. `progressed` and
/// `readyToFinalize` are resumable pauses, not failures; `abstained` is its own
/// ended state.
@visibleForTesting
SimulatorPhase simulatorPhaseFor(WorkflowAdvanceStatus status) =>
    switch (status) {
      WorkflowAdvanceStatus.completed ||
      WorkflowAdvanceStatus.partial => SimulatorPhase.completed,
      WorkflowAdvanceStatus.abstained => SimulatorPhase.abstained,
      WorkflowAdvanceStatus.cancelled => SimulatorPhase.cancelled,
      WorkflowAdvanceStatus.failed ||
      WorkflowAdvanceStatus.timedOut ||
      WorkflowAdvanceStatus.needsInput => SimulatorPhase.failed,
      WorkflowAdvanceStatus.waiting ||
      WorkflowAdvanceStatus.progressed ||
      WorkflowAdvanceStatus.readyToFinalize => SimulatorPhase.waiting,
    };

final class SimulatorTraceEntry {
  const SimulatorTraceEntry({
    required this.title,
    required this.detail,
    required this.at,
  });

  final String title;
  final String detail;
  final DateTime at;
}

final class SimulatorTaskView {
  const SimulatorTaskView({
    required this.id,
    required this.operation,
    required this.dependencies,
    required this.state,
  });

  final String id;
  final String operation;
  final List<String> dependencies;
  final TaskState state;
}

/// Drives a full phone-owned workflow with a scripted SLM and simulated workers.
final class OrchestratorSimulatorController extends ChangeNotifier {
  OrchestratorSimulatorController({
    SlmInference? inference,
    this.resourceMonitor,
    this._readProcessRssBytes,
    this.simulationDelay = const Duration(milliseconds: 250),
  }) : _inference = inference ?? _scriptedHost(),
       _ownsInference = inference == null {
    _append(
      'Ready',
      'Scripted Planner; simulated local workers; 2 GB RSS measurement target.',
    );
  }

  final SlmInference _inference;
  final bool _ownsInference;
  final ResourceMonitor? resourceMonitor;
  final Future<int?> Function()? _readProcessRssBytes;
  final Duration simulationDelay;
  final List<SimulatorTraceEntry> _trace = [];
  final List<SimulatorTaskView> _tasks = [];
  final StringBuffer _plannerOutput = StringBuffer();
  String question =
      'Can I prepare my tomato field tomorrow if rain is expected?';

  SimulatorPhase phase = SimulatorPhase.idle;
  String? finalAnswer;
  String? failure;
  String? failureDetail;
  bool plannerOutputStreaming = false;
  bool plannerOutputComplete = false;
  int? currentRssBytes;
  int? peakRssBytes;
  int _runNumber = 0;
  bool _disposed = false;
  bool _memoryExceeded = false;
  Completer<void>? _planningCancellation;
  WorkflowExecutor? _executor;
  String? _activeTurnId;

  /// Plan of the revision the executor is currently on. A Judge REVISE opens a
  /// new revision inside one advance, so this follows `report.plan`.
  ValidatedPlan? _activePlan;
  ValidatedPlan? _waitingPlan;
  DateTime? _waitingDeadline;
  Timer? _memoryTimer;

  List<SimulatorTraceEntry> get trace => List.unmodifiable(_trace);
  List<SimulatorTaskView> get tasks => List.unmodifiable(_tasks);
  String get plannerOutput => _plannerOutput.toString();
  bool get isRunning => phase == SimulatorPhase.running;
  bool get isWaiting => phase == SimulatorPhase.waiting;
  bool get isOverMemoryBudget =>
      peakRssBytes != null && peakRssBytes! > simulatorMemoryBudgetBytes;

  Future<void> run() async {
    if (isRunning || isWaiting || _disposed) return;
    _runNumber++;
    _trace.clear();
    _tasks.clear();
    finalAnswer = null;
    failure = null;
    failureDetail = null;
    _plannerOutput.clear();
    plannerOutputStreaming = false;
    plannerOutputComplete = false;
    phase = SimulatorPhase.running;
    _memoryExceeded = false;
    currentRssBytes = null;
    peakRssBytes = null;
    final cancellation = _planningCancellation = Completer<void>();
    _append(
      'Run $_runNumber started',
      'Mobile-owned, offline workflow. All specialist results are simulated.',
    );
    notifyListeners();
    await _sampleMemory();
    if (_memoryExceeded) return;
    _startMemorySampling();

    try {
      final now = DateTime.now();
      final turnId = 'simulator-$_runNumber';
      _activeTurnId = turnId;
      // The simulator plans with a scripted backend that loads no model, so it
      // is marked as needing no planning model; real device gates would not
      // apply to it. The gateway is not configured, so only Mobile is feasible.
      final settings = UserExecutionSettings();
      final decision = ExecutionModeResolver(ModeConfig()).resolve(
        RequestProfile(
          hasImage: false,
          imageBytes: 0,
          likelyOps: const {'weather.forecast', 'soil.assess'},
          liveDataNeeds: const {},
          cachedDataOps: const {},
          contextComplete: true,
          localCoverage: 1,
          fastPathEligible: true,
          historyRequested: false,
          hasPoint: false,
        ),
        settings,
        PlacementSnapshot(takenAt: now.toUtc()),
        planning: PlanningCapability(
          fastPathEligible: true,
          slmInstalled: false,
        ),
      );
      final modeResult = const ResolvedTurnBuilder().build(
        turnId: turnId,
        decision: decision,
        settings: settings,
      );
      if (modeResult is! ModeResolved) {
        throw StateError(
          'Simulator could not resolve its local execution mode.',
        );
      }
      final turn = modeResult.turn;
      _append('Mode resolved', 'Mobile mode; phone owns this workflow.');

      final catalog = _catalog(turn);
      final inputs = _planningInputs();
      final planningRequest = PlanningRequest(
        turn: turn,
        question: question.trim(),
        catalog: catalog,
        inputs: inputs,
        locale: 'en-LK',
        deadline: now.add(const Duration(minutes: 2)),
        cancellation: cancellation.future,
      );
      _append('Planning', 'Sending one request to ScriptedSlmBackend.');
      plannerOutputStreaming = true;
      notifyListeners();
      final planner = LocalSlmPlanner(
        inference: _inference,
        onOutput: _onPlannerOutput,
      );
      final proposal = await planner.propose(planningRequest);
      plannerOutputStreaming = false;
      plannerOutputComplete = true;
      if (_memoryExceeded) return;
      _append(
        'Planner proposal received',
        '${proposal.tasks.length} task proposals; output will be validated.',
      );

      final validation = PlanValidator().validate(
        ValidatePlanRequest(
          proposal: proposal,
          turn: turn,
          catalog: catalog,
          inputs: inputs,
        ),
      );
      if (validation.status != PlanValidationStatus.valid) {
        throw StateError(
          'Plan rejected: ${validation.issues.map((issue) => issue.code.name).join(', ')}',
        );
      }
      final plan = validation.plan!;
      _activePlan = plan;
      _tasks
        ..clear()
        ..addAll([
          for (final task in plan.tasks)
            SimulatorTaskView(
              id: task.id,
              operation: task.operationId.value,
              dependencies: task.dependencies,
              state: TaskState.pending,
            ),
        ]);
      _append(
        'Plan validated',
        '${plan.tasks.length} tasks; dependency edges derived from typed inputs.',
      );
      notifyListeners();

      final executor = _buildExecutor(plan, catalog);
      _executor = executor;
      final workflowDeadline = now.add(const Duration(minutes: 2));
      final values = _initialValues();
      final initialVersions = {
        for (final entry in values.entries)
          entry.key: ConsumedInputVersion(
            key: entry.key,
            version: 1,
            digest: 'sim:${entry.value.value}',
          ),
      };
      final report = await executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: workflowDeadline,
          locale: 'en-LK',
          initialSnapshotSequence: 0,
          initialInputVersions: initialVersions,
        ),
      );
      if (_memoryExceeded) return;
      _applyReport(report);
      if (phase == SimulatorPhase.waiting) {
        _waitingPlan = report.plan;
        _waitingDeadline = workflowDeadline;
      }
    } catch (error) {
      plannerOutputStreaming = false;
      plannerOutputComplete =
          error is PlannerException &&
          (error.code == PlannerFailureCode.invalidResponse ||
              error.code == PlannerFailureCode.unsupportedRequest);
      if (_memoryExceeded) return;
      if (_planningCancellation?.isCompleted ?? false) {
        phase = SimulatorPhase.cancelled;
      } else {
        phase = SimulatorPhase.failed;
        final description = _describeFailure(error);
        failure = description.message;
        failureDetail = description.detail;
        _append('Workflow failed', failure!);
      }
    } finally {
      _memoryTimer?.cancel();
      _memoryTimer = null;
      await _sampleMemory();
      if (!isWaiting) {
        _executor = null;
        _waitingPlan = null;
        _waitingDeadline = null;
        _activePlan = null;
        _activeTurnId = null;
      }
      _planningCancellation = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (!isRunning && !isWaiting) return;
    final planningCancellation = _planningCancellation;
    if (planningCancellation != null && !planningCancellation.isCompleted) {
      planningCancellation.complete();
    }
    final executor = _executor;
    final turnId = _activeTurnId;
    if (executor != null && turnId != null) {
      try {
        // Any revision up to the active one cancels the whole turn; use the
        // revision this controller last saw (a Judge REVISE may have moved on).
        await executor.cancel(
          CancelTurnRequest(
            turnId: turnId,
            revision: _activePlan?.turn.revision ?? 1,
          ),
        );
      } on StateError {
        // The workflow may not exist in the store yet (cancelled in planning).
      }
    }
    phase = SimulatorPhase.cancelled;
    _waitingPlan = null;
    _waitingDeadline = null;
    _activePlan = null;
    _executor = null;
    _activeTurnId = null;
    _append('Cancellation requested', 'Any active task is asked to stop.');
    notifyListeners();
  }

  /// Re-evaluates waiting tasks against a newly sampled placement context.
  /// The existing plan and Blackboard snapshot remain the same.
  Future<void> retryWaitingPlacement() async {
    if (!isWaiting || _disposed) return;
    final executor = _executor;
    final plan = _waitingPlan;
    final deadline = _waitingDeadline;
    if (executor == null || plan == null || deadline == null) {
      phase = SimulatorPhase.failed;
      failure = 'Waiting workflow state is unavailable.';
      failureDetail = 'Reset and start a new simulation run.';
      notifyListeners();
      return;
    }
    phase = SimulatorPhase.running;
    failure = null;
    failureDetail = null;
    _activeTurnId = plan.turn.turnId;
    _activePlan = plan;
    _append(
      'Placement retry started',
      'Refreshing current device and network observations before reconsidering waiting tasks.',
    );
    _startMemorySampling();
    try {
      await _sampleMemory();
      if (_memoryExceeded) return;
      _applyReport(await executor.advance(plan, deadline, locale: 'en-LK'));
      if (phase == SimulatorPhase.waiting) {
        _waitingPlan = _activePlan;
      }
    } catch (error) {
      if (_memoryExceeded) return;
      final description = _describeFailure(error);
      phase = SimulatorPhase.failed;
      failure = description.message;
      failureDetail = description.detail;
      _append('Placement retry failed', failure!);
    } finally {
      _memoryTimer?.cancel();
      _memoryTimer = null;
      await _sampleMemory();
      if (!isWaiting) {
        _executor = null;
        _waitingPlan = null;
        _waitingDeadline = null;
        _activePlan = null;
        _activeTurnId = null;
      }
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> reset() async {
    if (isRunning || isWaiting) await cancel();
    _trace.clear();
    _tasks.clear();
    finalAnswer = null;
    failure = null;
    failureDetail = null;
    _plannerOutput.clear();
    plannerOutputStreaming = false;
    plannerOutputComplete = false;
    phase = SimulatorPhase.idle;
    _append(
      'Ready',
      'Scripted Planner; simulated local workers; 2 GB RSS measurement target.',
    );
    notifyListeners();
  }

  WorkflowExecutor _buildExecutor(
    ValidatedPlan plan,
    OperationCatalog catalog,
  ) {
    final descriptors = {
      for (final task in plan.tasks)
        task.operationId.value: ImplementationDescriptor(
          implementationId: '${task.operationId.value}.local.simulated',
          operationId: task.operationId,
          site: ExecutionSite.local,
          contractVersion: catalog.operation(task.operationId)!.contractVersion,
          implementationVersion: 'scripted-worker-1',
          supportedLocales: const {'en-LK'},
          privacyClasses: const {'public'},
        ),
    };
    final contextSource = _SimulatorPlacementContext(
      // Placement context is built for the snapshot's revision: a Judge REVISE
      // re-run is revision 2+, and the request provider rejects a revision-1
      // turn/catalog for it.
      turnFor: (revision) => ResolvedTurn(
        turnId: plan.turn.turnId,
        revision: revision,
        mode: plan.turn.mode,
        coordinator: plan.turn.coordinator,
        allowedSites: plan.turn.allowedSites,
        permissions: plan.turn.permissions,
        policyVersion: plan.turn.policyVersion,
      ),
      catalogFor: _catalog,
      descriptors: descriptors,
      resourceMonitor: resourceMonitor,
      onObservations: (detail) => _append('Placement context sampled', detail),
      onMemoryDerived: (detail) => _append('Memory estimate', detail),
    );
    final placement = PolicyTaskPlacementCoordinator(
      policy: TaskPlacementPolicy(),
      requestProvider: CatalogPlacementRequestProvider(contextSource),
      implementationResolver: contextSource,
    );
    return WorkflowExecutor(
      stateStore: InMemoryWorkflowStateStore(),
      catalogProvider: (revisionPlan) => _catalog(revisionPlan.turn),
      placement: placement,
      inputResolver: _SimulatorInputResolver(_initialValues()),
      taskRunner: _ScriptedTaskRunner(
        onTaskStarted: (taskId) => _onTaskStarted(taskId),
        onTaskCompleted: (taskId) => _onTaskCompleted(taskId),
        delay: simulationDelay,
      ),
      identityGenerator: _SimulatorIdentityGenerator(),
      finalizer: _SimulatorFinalizer(
        onFinalize: () => _append(
          'Synthesis and Judge',
          'Deterministic demo finalizer; no SLM judgment was performed.',
        ),
      ),
    );
  }

  Future<void> _sampleMemory() async {
    final read = _readProcessRssBytes;
    if (read == null) return;
    // A read can outlive its run (the final read awaits in `finally`). Only
    // the run that started it may record the sample or fail the workflow.
    final sampledRun = _runNumber;
    int? value;
    try {
      value = await read();
    } catch (_) {
      return;
    }
    if (value == null || _disposed || sampledRun != _runNumber) return;
    currentRssBytes = value;
    if (peakRssBytes == null || value > peakRssBytes!) peakRssBytes = value;
    if (value > simulatorMemoryBudgetBytes && !_memoryExceeded) {
      final wasRunning = isRunning;
      _memoryExceeded = true;
      failure = 'App RSS exceeded the 2 GB simulator budget.';
      failureDetail =
          'Current process RSS was ${_formatBytes(value)}. The workflow was stopped before continuing.';
      phase = SimulatorPhase.failed;
      _append('Memory budget exceeded', failure!);
      final planningCancellation = _planningCancellation;
      if (wasRunning &&
          planningCancellation != null &&
          !planningCancellation.isCompleted) {
        planningCancellation.complete();
      }
      final executor = _executor;
      final turnId = _activeTurnId;
      if (executor != null && turnId != null) {
        unawaited(
          executor.cancel(
            CancelTurnRequest(
              turnId: turnId,
              revision: _activePlan?.turn.revision ?? 1,
            ),
          ),
        );
      }
    }
    if (!_disposed) notifyListeners();
  }

  void _startMemorySampling() {
    if (_readProcessRssBytes == null) return;
    _memoryTimer?.cancel();
    _memoryTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_sampleMemory());
    });
  }

  void _onTaskStarted(String taskId) {
    _setTaskState(taskId, TaskState.running);
    _append('Task started', '$taskId is running on a simulated local worker.');
  }

  void _onTaskCompleted(String taskId) {
    _append(
      'Simulated result returned',
      '$taskId returned a typed worker result.',
    );
  }

  void _setTaskState(String taskId, TaskState state) {
    final index = _tasks.indexWhere((task) => task.id == taskId);
    if (index < 0) return;
    final previous = _tasks[index];
    _tasks[index] = SimulatorTaskView(
      id: previous.id,
      operation: previous.operation,
      dependencies: previous.dependencies,
      state: state,
    );
    if (!_disposed) notifyListeners();
  }

  void _append(String title, String detail) {
    _trace.add(
      SimulatorTraceEntry(title: title, detail: detail, at: DateTime.now()),
    );
    if (!_disposed) notifyListeners();
  }

  void _applyReport(WorkflowAdvanceReport report) {
    final plan = report.plan;
    _activePlan = plan;
    _tasks
      ..clear()
      ..addAll([
        for (final task in report.snapshot.tasks)
          SimulatorTaskView(
            id: task.taskId,
            operation: plan.tasks
                .firstWhere((candidate) => candidate.id == task.taskId)
                .operationId
                .value,
            dependencies: task.dependencies,
            state: task.state,
          ),
      ]);
    finalAnswer = report.outcome?.finalText;
    final outcomeDetail = report.outcome?.safeReason;
    final nextPhase = simulatorPhaseFor(report.status);
    final (title, detail) = switch (report.status) {
      WorkflowAdvanceStatus.completed => (
        'Workflow completed',
        report.outcome?.status.name ?? report.status.name,
      ),
      WorkflowAdvanceStatus.partial => (
        'Workflow completed partially',
        outcomeDetail ?? 'Some results are missing.',
      ),
      WorkflowAdvanceStatus.abstained => (
        'Workflow abstained',
        outcomeDetail ?? 'The Judge withheld an answer.',
      ),
      WorkflowAdvanceStatus.cancelled => (
        'Workflow cancelled',
        'The turn was cancelled.',
      ),
      WorkflowAdvanceStatus.failed => (
        'Workflow ended',
        outcomeDetail ?? 'The workflow failed.',
      ),
      WorkflowAdvanceStatus.timedOut => (
        'Workflow ended',
        outcomeDetail ?? 'The workflow exceeded its time limit.',
      ),
      WorkflowAdvanceStatus.needsInput => (
        'Workflow ended',
        outcomeDetail ?? 'The workflow needs input the simulator cannot give.',
      ),
      WorkflowAdvanceStatus.waiting => (
        'Placement waiting',
        'Placement conditions are not yet suitable. Retry to refresh observations; the validated plan and Blackboard state are retained.',
      ),
      WorkflowAdvanceStatus.progressed => (
        'Workflow paused',
        'Some tasks could not be placed yet. Retry to continue; completed results are retained.',
      ),
      WorkflowAdvanceStatus.readyToFinalize => (
        'Workflow ready to finalize',
        'All tasks settled but no outcome was committed. Retry to run synthesis and the Judge.',
      ),
    };
    phase = nextPhase;
    if (nextPhase == SimulatorPhase.failed) {
      failure = title;
      failureDetail = detail;
    }
    _append(title, detail);
  }

  void _onPlannerOutput(String text) {
    _plannerOutput.write(text);
    if (kDebugMode) debugPrint('[Croptimum Planner output] $text');
    if (!_disposed) notifyListeners();
  }

  ({String message, String detail}) _describeFailure(Object error) {
    if (error is! PlannerException) {
      return (
        message: error.toString(),
        detail: 'See the execution trace for the last completed stage.',
      );
    }
    return switch (error.code) {
      PlannerFailureCode.cancelled => (
        message: 'Planner request was cancelled.',
        detail: 'Planning stopped before plan validation or task execution.',
      ),
      PlannerFailureCode.deadlineExceeded => (
        message: 'Planner exceeded its two-minute time limit.',
        detail: 'Planning stopped before task execution. Try a shorter request or retry.',
      ),
      PlannerFailureCode.invalidResponse => (
        message: 'The Planner returned an unreadable plan.',
        detail: 'The proposal did not match the required plan format, so validation and task execution did not start.',
      ),
      PlannerFailureCode.unsupportedRequest => (
        message: 'No available operation covers this request.',
        detail: 'The Planner declined the request, so no specialist tasks ran.',
      ),
      PlannerFailureCode.inferenceFailed => _describeInferenceFailure(
        error.inferenceFailureReason,
      ),
    };
  }

  ({String message, String detail}) _describeInferenceFailure(
    SlmFailureReason? reason,
  ) => switch (reason) {
    SlmFailureReason.invalidRequest => (
      message: 'The local Planner request was rejected.',
      detail: 'Review the request and output limits. No specialist tasks ran.',
    ),
    SlmFailureReason.contextOverflow => (
      message: 'The Planner request exceeds the local context limit.',
      detail: 'Shorten the request and retry. No specialist tasks ran.',
    ),
    SlmFailureReason.cancelled => (
      message: 'Local planning was cancelled.',
      detail: 'Planning stopped before plan validation or task execution.',
    ),
    SlmFailureReason.timedOut => (
      message: 'Local planning timed out.',
      detail: 'Try a shorter request and run the simulation again.',
    ),
    SlmFailureReason.unavailable || SlmFailureReason.runtimeFailure || null => (
      message: 'The local Planner could not complete the request.',
      detail: 'The workflow stopped before plan validation, so no specialist tasks ran.',
    ),
  };

  String _formatBytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';

  List<PlanningInput> _planningInputs() => const [
    PlanningInput(name: 'date', type: ValueType('Date'), present: true),
    PlanningInput(name: 'crop', type: ValueType('Crop'), present: true),
  ];

  Map<String, TypedValue> _initialValues() => {
    'date': const TypedValue(
      type: ValueType('Date'),
      value: 'tomorrow (simulated)',
    ),
    'crop': const TypedValue(
      type: ValueType('Crop'),
      value: 'tomato (simulated)',
    ),
  };

  OperationCatalog _catalog(ResolvedTurn turn) => OperationCatalog(
    turnId: turn.turnId,
    revision: turn.revision,
    mode: turn.mode,
    policyVersion: turn.policyVersion,
    version: 1,
    operations: [
      OperationSpec(
        id: const OperationId('weather.forecast'),
        summary: 'Retrieve a simulated forecast for a requested date.',
        inputs: const [
          InputPortSpec(name: 'date', type: ValueType('Date'), required: true),
        ],
        outputType: const ValueType('Forecast'),
        contractVersion: 1,
      ),
      OperationSpec(
        id: const OperationId('soil.assess'),
        summary: 'Assess simulated field preparation using forecast and crop.',
        inputs: const [
          InputPortSpec(name: 'crop', type: ValueType('Crop'), required: true),
          InputPortSpec(
            name: 'forecast',
            type: ValueType('Forecast'),
            required: true,
          ),
        ],
        outputType: const ValueType('Advice'),
        contractVersion: 1,
      ),
    ],
  );

  static LocalSlmHost _scriptedHost() => LocalSlmHost(
    ScriptedSlmBackend(
      respond: (_, _) => SlmGeneration(
        output: simulatorPlannerProposal,
        outputTokens: simulatorPlannerProposal.length,
      ),
    ),
    residency: const ChatSlmResidency(gracePeriod: Duration.zero),
  );

  @override
  void dispose() {
    if (isRunning || isWaiting) unawaited(cancel());
    _disposed = true;
    _memoryTimer?.cancel();
    final inference = _inference;
    if (_ownsInference && inference is LocalSlmHost) {
      unawaited(inference.close());
    }
    super.dispose();
  }
}

final class _SimulatorPlacementContext
    implements PlacementRuntimeContextSource, PlacementImplementationResolver {
  _SimulatorPlacementContext({
    required this.turnFor,
    required this.catalogFor,
    required this.descriptors,
    required this.resourceMonitor,
    required this.onObservations,
    required this.onMemoryDerived,
  });

  final ResolvedTurn Function(int revision) turnFor;
  final OperationCatalog Function(ResolvedTurn turn) catalogFor;
  final Map<String, ImplementationDescriptor> descriptors;
  final ResourceMonitor? resourceMonitor;
  final void Function(String detail) onObservations;
  final void Function(String detail) onMemoryDerived;
  bool _reportedDerivedMemory = false;

  static const _maxObservationAge = Duration(seconds: 15);
  static final _unknownObservationTime = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Future<PlacementRuntimeContext> read(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final now = DateTime.now();
    final turn = turnFor(snapshot.revision);
    final catalog = catalogFor(turn);
    final observations = await _readObservations(now);
    if (observations.memoryDerivedFromBudget) {
      if (!_reportedDerivedMemory) {
        _reportedDerivedMemory = true;
        onMemoryDerived(
          'Available memory (${_formatMib(observations.availableMemoryBytes)}) is '
          'derived from the ${_formatMib(simulatorMemoryBudgetBytes)} simulator '
          'budget because the platform gave no system memory reading.',
        );
      }
    } else {
      _reportedDerivedMemory = false;
    }
    onObservations(
      'Memory available for this task: ${_formatMib(observations.availableMemoryBytes)}; '
      'thermal: ${observations.thermalState.name}; '
      'network: ${observations.networkConnected ? 'validated' : 'unavailable'}.',
    );
    final candidates = [descriptors[task.operationId.value]!];
    return PlacementRuntimeContext(
      turn: turn,
      catalog: catalog,
      candidates: candidates,
      availability: {
        for (final descriptor in candidates)
          descriptor.implementationId: ImplementationAvailability(
            implementationId: descriptor.implementationId,
            generation: 1,
            ready: true,
            observedAt: now,
          ),
      },
      inputDigest: 'sim:${task.id}:${snapshot.sequence}',
      resources: PlacementResourceSnapshot(
        observedAt: observations.memoryObservedAt,
        availableMemoryBytes: observations.availableMemoryBytes,
        thermalState: observations.thermalState,
        batteryFraction: observations.batteryFraction,
        isCharging: observations.isCharging,
      ),
      network: NetworkSnapshot(
        observedAt: observations.networkObservedAt,
        connected: observations.networkConnected,
        metered: observations.metered,
        estimatedUpstreamBytesPerSecond: observations.uploadBytesPerSecond,
        estimatedDownstreamBytesPerSecond: observations.downloadBytesPerSecond,
        roundTripTime: observations.roundTripTime,
      ),
      budget: ExecutionBudget(
        deadline: now.add(const Duration(minutes: 2)),
        remainingMemoryBytes: observations.availableMemoryBytes,
        remainingTransferBytes: 0,
        remainingAttempts: 4,
      ),
      now: now,
      locale: 'en-LK',
      estimates: {
        for (final descriptor in candidates)
          descriptor.implementationId: ImplementationCostEstimate(
            implementationId: descriptor.implementationId,
            observedAt: now,
            estimatedLatency: const Duration(milliseconds: 5),
            conservativeLatency: const Duration(milliseconds: 20),
            estimatedTransferBytes: 0,
            estimatedPeakMemoryBytes: 8 * 1024 * 1024,
            qualityLoss: 0,
          ),
      },
    );
  }

  Future<_PlacementObservations> _readObservations(DateTime now) async {
    final monitor = resourceMonitor;
    if (monitor == null) {
      return _PlacementObservations.simulated(
        now: now,
        memoryBudgetBytes: simulatorMemoryBudgetBytes,
      );
    }

    ResourceSnapshot snapshot;
    try {
      snapshot = await monitor.refresh(const {
        ResourceSignal.memory,
        ResourceSignal.power,
        ResourceSignal.thermal,
        ResourceSignal.connectivity,
      }, maxAge: Duration.zero);
    } catch (_) {
      snapshot = monitor.latest;
    }

    final memoryTime = _freshWallClockTime(
      monitor,
      snapshot.memory.observedAt,
      now,
    );
    final memory = memoryTime == null ? null : snapshot.memory.value;
    final hasSystemReading = snapshot.memory.value?.availableBytes != null;
    final appRss = memory?.processRssBytes;
    final appBudgetRemaining = appRss == null
        ? simulatorMemoryBudgetBytes
        : (simulatorMemoryBudgetBytes - appRss)
              .clamp(0, simulatorMemoryBudgetBytes)
              .toInt();
    // Three cases:
    //  - fresh system reading: bounded by the app budget remaining;
    //  - stale system reading: no capacity claimed (0) and an unknown time, so
    //    placement waits for a fresh sample (15 s freshness rule);
    //  - no system reading at all (platform does not report it): derive from
    //    the simulator budget and stamp it now so placement can proceed.
    final memoryDerivedFromBudget = !hasSystemReading;
    final systemAvailable = memory?.availableBytes;
    final availableMemory = memoryDerivedFromBudget
        ? appBudgetRemaining
        : systemAvailable == null || memoryTime == null
        ? 0
        : systemAvailable.clamp(0, appBudgetRemaining).toInt();

    final thermalTime = _freshWallClockTime(
      monitor,
      snapshot.thermal.observedAt,
      now,
    );
    final thermal = thermalTime == null
        ? ThermalState.unavailable
        : _mapThermal(snapshot.thermal.value);

    final powerTime = _freshWallClockTime(
      monitor,
      snapshot.power.observedAt,
      now,
    );
    final power = powerTime == null ? null : snapshot.power.value;
    final batteryPercent = power?.batteryPercent;

    final connectivityTime = _freshWallClockTime(
      monitor,
      snapshot.connectivity.observedAt,
      now,
    );
    final connectivity = connectivityTime == null
        ? null
        : snapshot.connectivity.value;
    final gatewayTime = _freshWallClockTime(
      monitor,
      snapshot.gateway.observedAt,
      now,
    );
    final gateway = gatewayTime == null ? null : snapshot.gateway.value;
    final validatedNetwork =
        connectivity?.connected == true && connectivity?.validated == true;

    return _PlacementObservations(
      memoryObservedAt: memoryDerivedFromBudget
          ? now
          : memoryTime ?? _unknownObservationTime,
      memoryDerivedFromBudget: memoryDerivedFromBudget,
      availableMemoryBytes: availableMemory,
      thermalState: thermal,
      batteryFraction: batteryPercent == null
          ? null
          : (batteryPercent / 100).clamp(0, 1).toDouble(),
      isCharging: power?.charging,
      networkObservedAt: connectivityTime ?? _unknownObservationTime,
      networkConnected: validatedNetwork && gateway?.reachable != false,
      metered: connectivity?.metered,
      uploadBytesPerSecond: gateway?.reachable == true
          ? gateway?.uploadBytesPerSecond?.round()
          : null,
      downloadBytesPerSecond: gateway?.reachable == true
          ? gateway?.downloadBytesPerSecond?.round()
          : null,
      roundTripTime: gateway?.reachable == true ? gateway?.roundTripTime : null,
    );
  }

  DateTime? _freshWallClockTime(
    ResourceMonitor monitor,
    Duration? observedAt,
    DateTime wallClockNow,
  ) {
    if (observedAt == null) return null;
    final age = monitor.now - observedAt;
    if (age.isNegative || age > _maxObservationAge) return null;
    return wallClockNow.subtract(age);
  }

  ThermalState _mapThermal(ThermalStatus? thermal) => switch (thermal) {
    ThermalStatus.none => ThermalState.nominal,
    ThermalStatus.light => ThermalState.light,
    ThermalStatus.moderate => ThermalState.moderate,
    ThermalStatus.severe => ThermalState.severe,
    ThermalStatus.critical ||
    ThermalStatus.emergency ||
    ThermalStatus.shutdown => ThermalState.critical,
    null => ThermalState.unavailable,
  };

  String _formatMib(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MiB';

  @override
  Future<ImplementationDescriptor?> resolve(String implementationId) async {
    for (final descriptor in descriptors.values) {
      if (descriptor.implementationId == implementationId) return descriptor;
    }
    return null;
  }
}

final class _PlacementObservations {
  const _PlacementObservations({
    required this.memoryObservedAt,
    this.memoryDerivedFromBudget = false,
    required this.availableMemoryBytes,
    required this.thermalState,
    required this.batteryFraction,
    required this.isCharging,
    required this.networkObservedAt,
    required this.networkConnected,
    required this.metered,
    required this.uploadBytesPerSecond,
    required this.downloadBytesPerSecond,
    required this.roundTripTime,
  });

  factory _PlacementObservations.simulated({
    required DateTime now,
    required int memoryBudgetBytes,
  }) => _PlacementObservations(
    memoryObservedAt: now,
    availableMemoryBytes: memoryBudgetBytes,
    thermalState: ThermalState.nominal,
    batteryFraction: null,
    isCharging: null,
    networkObservedAt: now,
    networkConnected: false,
    metered: null,
    uploadBytesPerSecond: null,
    downloadBytesPerSecond: null,
    roundTripTime: null,
  );

  final DateTime memoryObservedAt;

  /// True when no system memory reading existed and the value comes from the
  /// simulator budget (minus process RSS when known).
  final bool memoryDerivedFromBudget;
  final int availableMemoryBytes;
  final ThermalState thermalState;
  final double? batteryFraction;
  final bool? isCharging;
  final DateTime networkObservedAt;
  final bool networkConnected;
  final bool? metered;
  final int? uploadBytesPerSecond;
  final int? downloadBytesPerSecond;
  final Duration? roundTripTime;
}

final class _SimulatorInputResolver implements TaskInputResolver {
  _SimulatorInputResolver(this.turnInputs);

  final Map<String, TypedValue> turnInputs;

  @override
  Future<ResolvedTaskInputs> resolve({
    required ValidatedTask task,
    required WorkflowSnapshot snapshot,
    required ImplementationDescriptor implementation,
  }) async {
    final values = <String, TypedValue>{};
    final reads = <ConsumedInputVersion>[];
    for (final binding in task.inputs.entries) {
      final source = binding.value;
      if (source.sourceKind == InputSourceKind.turnInput) {
        values[binding.key] = turnInputs[source.sourceId]!;
        reads.add(snapshot.currentInputVersions[source.sourceId]!);
      } else if (source.sourceKind == InputSourceKind.taskOutput) {
        final taskId = source.sourceId!;
        final result = snapshot.acceptedResults[taskId]!;
        values[binding.key] = result.payload!;
        reads.add(snapshot.currentInputVersions[taskOutputVersionKey(taskId)]!);
      }
    }
    final digest = reads
        .map((read) => '${read.key}:${read.version}:${read.digest}')
        .join('|');
    return ResolvedTaskInputs(
      values: values,
      reads: reads,
      digest: 'sim:$digest',
    );
  }
}

final class _ScriptedTaskRunner implements TaskRunner {
  _ScriptedTaskRunner({
    required this.onTaskStarted,
    required this.onTaskCompleted,
    required this.delay,
  });

  final void Function(String) onTaskStarted;
  final void Function(String) onTaskCompleted;
  final Duration delay;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final taskId = request.correlation.taskId;
    onTaskStarted(taskId);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final outputType = switch (request.correlation.operationId.value) {
      'weather.forecast' => const ValueType('Forecast'),
      'soil.assess' => const ValueType('Advice'),
      _ => throw StateError('Unsupported simulator operation.'),
    };
    onTaskCompleted(taskId);
    return TaskOutcome(
      correlation: request.correlation,
      status: TaskResultStatus.succeeded,
      payload: TypedValue(
        type: outputType,
        value: taskId == 'weather'
            ? 'Simulated light rain tomorrow.'
            : 'Simulated advice: check field drainage before preparation.',
      ),
      reads: request.reads,
      outputDigest: 'sim-output:$taskId:${request.correlation.inputDigest}',
      producedAt: DateTime.now(),
      implementationVersion: 'scripted-worker-1',
    );
  }
}

final class _SimulatorFinalizer implements WorkflowFinalizer {
  _SimulatorFinalizer({required this.onFinalize});

  final void Function() onFinalize;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    onFinalize();
    return FinalizationProposal(
      decision: JudgeDecision.pass,
      finalText: 'SIMULATED RESULT: Light rain is expected tomorrow. For the tomato field, check drainage before preparation. This is a scripted demonstration, not agricultural advice.',
    );
  }
}

final class _SimulatorIdentityGenerator implements RequestIdentityGenerator {
  int _value = 0;

  @override
  String createId() => 'sim-request-${++_value}';
}
