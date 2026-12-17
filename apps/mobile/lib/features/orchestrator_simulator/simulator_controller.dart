import 'dart:async';

import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';

import 'simulator_prompts.dart';

const simulatorMemoryBudgetBytes = 2 * 1024 * 1024 * 1024;

enum SimulatorPhase { idle, running, completed, failed, cancelled }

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
  Timer? _memoryTimer;

  List<SimulatorTraceEntry> get trace => List.unmodifiable(_trace);
  List<SimulatorTaskView> get tasks => List.unmodifiable(_tasks);
  String get plannerOutput => _plannerOutput.toString();
  bool get isRunning => phase == SimulatorPhase.running;
  bool get isOverMemoryBudget =>
      peakRssBytes != null && peakRssBytes! > simulatorMemoryBudgetBytes;

  Future<void> run() async {
    if (isRunning || _disposed) return;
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
      final modeResult = ModeResolver().resolve(
        ModeResolutionRequest(
          turnId: turnId,
          preference: ModePreference.mobile,
          profile: const TurnRequestProfile(),
          permissions: const ExecutionPermissions(),
          capabilities: ModeCapabilities(
            observedAt: now,
            localCoordinatorAvailable: true,
            localPlannerAvailable: true,
            cloudGatewayReachable: false,
            cloudCoordinatorAvailable: false,
            localOperationIds: const {'weather.forecast', 'soil.assess'},
          ),
          now: now,
        ),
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
          deadline: now.add(const Duration(minutes: 2)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
          initialInputVersions: initialVersions,
        ),
      );
      if (_memoryExceeded) return;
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
      phase = switch (report.status) {
        WorkflowAdvanceStatus.completed => SimulatorPhase.completed,
        WorkflowAdvanceStatus.cancelled => SimulatorPhase.cancelled,
        _ => SimulatorPhase.failed,
      };
      _append(
        phase == SimulatorPhase.completed
            ? 'Workflow completed'
            : 'Workflow ended',
        report.outcome?.status.name ?? report.status.name,
      );
    } catch (error) {
      plannerOutputStreaming = false;
      plannerOutputComplete =
          error is PlannerException &&
          error.code == PlannerFailureCode.invalidResponse;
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
      _executor = null;
      _activeTurnId = null;
      _planningCancellation = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (!isRunning) return;
    final planningCancellation = _planningCancellation;
    if (planningCancellation != null && !planningCancellation.isCompleted) {
      planningCancellation.complete();
    }
    final executor = _executor;
    final turnId = _activeTurnId;
    if (executor != null && turnId != null) {
      try {
        await executor.cancel(CancelTurnRequest(turnId: turnId, revision: 1));
      } catch (_) {
        // The active operation may still be in planning before a workflow exists.
      }
    }
    phase = SimulatorPhase.cancelled;
    _append('Cancellation requested', 'Any active task is asked to stop.');
    notifyListeners();
  }

  Future<void> reset() async {
    if (isRunning) await cancel();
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
      turn: plan.turn,
      catalog: catalog,
      descriptors: descriptors,
    );
    final placement = PolicyTaskPlacementCoordinator(
      policy: PlacementPolicy(),
      requestProvider: CatalogPlacementRequestProvider(contextSource),
      implementationResolver: contextSource,
    );
    return WorkflowExecutor(
      stateStore: InMemoryWorkflowStateStore(),
      catalogProvider: (_) => catalog,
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
    int? value;
    try {
      value = await read();
    } catch (_) {
      return;
    }
    if (value == null || _disposed) return;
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
          executor.cancel(CancelTurnRequest(turnId: turnId, revision: 1)),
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
    if (isRunning) unawaited(cancel());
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
    required this.turn,
    required this.catalog,
    required this.descriptors,
  });

  final ResolvedTurn turn;
  final OperationCatalog catalog;
  final Map<String, ImplementationDescriptor> descriptors;

  @override
  Future<PlacementRuntimeContext> read(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final now = DateTime.now();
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
        observedAt: now,
        availableMemoryBytes: simulatorMemoryBudgetBytes,
        thermalState: ThermalState.nominal,
      ),
      network: NetworkSnapshot(observedAt: now, connected: false),
      budget: ExecutionBudget(
        deadline: now.add(const Duration(minutes: 2)),
        remainingMemoryBytes: simulatorMemoryBudgetBytes,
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

  @override
  Future<ImplementationDescriptor?> resolve(String implementationId) async {
    for (final descriptor in descriptors.values) {
      if (descriptor.implementationId == implementationId) return descriptor;
    }
    return null;
  }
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
  Future<TaskResult> run(TaskRequest request) async {
    final taskId = request.correlation.taskId;
    onTaskStarted(taskId);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final outputType = switch (request.correlation.operationId.value) {
      'weather.forecast' => const ValueType('Forecast'),
      'soil.assess' => const ValueType('Advice'),
      _ => throw StateError('Unsupported simulator operation.'),
    };
    onTaskCompleted(taskId);
    return TaskResult(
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
