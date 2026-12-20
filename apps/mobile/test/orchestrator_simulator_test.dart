import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:croptimum_mobile/features/orchestrator_simulator/simulator_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('runs a scripted plan through validation, dependencies, executor and Blackboard', () async {
    final controller = OrchestratorSimulatorController(
      simulationDelay: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.run();

    expect(controller.phase, SimulatorPhase.completed);
    expect(controller.tasks, hasLength(2));
    expect(controller.tasks[0].state, TaskState.succeeded);
    expect(controller.tasks[1].state, TaskState.succeeded);
    expect(controller.tasks[1].dependencies, ['weather']);
    expect(controller.finalAnswer, contains('SIMULATED RESULT'));
    expect(controller.finalAnswer, contains('not agricultural advice'));
    expect(controller.plannerOutput, contains('weather.forecast'));
    expect(controller.plannerOutputComplete, isTrue);
    expect(
      controller.trace.map((entry) => entry.title),
      containsAllInOrder([
        'Mode resolved',
        'Planning',
        'Planner proposal received',
        'Plan validated',
        'Task started',
        'Simulated result returned',
        'Synthesis and Judge',
        'Workflow completed',
      ]),
    );
  });

  test(
    'rejects malformed scripted SLM output before creating task work',
    () async {
      final controller = OrchestratorSimulatorController(
        inference: _FakeInference(const SlmSuccess('not-json', _metrics)),
        simulationDelay: Duration.zero,
      );
      addTearDown(controller.dispose);

      await controller.run();

      expect(controller.phase, SimulatorPhase.failed);
      expect(controller.tasks, isEmpty);
      expect(controller.failureDetail, contains('required plan format'));
      expect(
        controller.trace.map((entry) => entry.title),
        isNot(contains('Task started')),
      );
    },
  );

  test(
    'blocks a run before inference if measured app RSS exceeds 2 GB',
    () async {
      final inference = _FakeInference(const SlmSuccess('{}', _metrics));
      final controller = OrchestratorSimulatorController(
        inference: inference,
        readProcessRssBytes: () async => simulatorMemoryBudgetBytes + 1,
      );
      addTearDown(controller.dispose);

      await controller.run();

      expect(controller.phase, SimulatorPhase.failed);
      expect(controller.isOverMemoryBudget, isTrue);
      expect(controller.failure, contains('2 GB'));
      expect(inference.requests, isEmpty);
    },
  );

  test('ignores a late RSS sample that belongs to an earlier run', () async {
    Completer<int?>? late;
    var calls = 0;
    final controller = OrchestratorSimulatorController(
      inference: _FakeInference(const SlmSuccess('{}', _metrics)),
      readProcessRssBytes: () {
        calls++;
        // Read 1 starts run one; read 2 is run one's final read, held open.
        if (calls == 2) return (late = Completer<int?>()).future;
        return Future<int?>.value(1);
      },
    );
    addTearDown(controller.dispose);

    final first = controller.run();
    while (late == null || controller.isRunning) {
      await pumpEventQueue();
    }
    // Run one is already visible as finished while its last read is pending.
    final second = controller.run();
    await pumpEventQueue();
    late!.complete(simulatorMemoryBudgetBytes + 1);
    await pumpEventQueue();

    expect(controller.failure ?? '', isNot(contains('2 GB')));
    await first;
    await second;
    expect(controller.isOverMemoryBudget, isFalse);
  });

  test(
    'describes inference failures without starting specialist work',
    () async {
      final inference = _FakeInference(
        const SlmFailure(SlmFailureReason.runtimeFailure, _metrics),
      );
      final controller = OrchestratorSimulatorController(inference: inference);
      addTearDown(controller.dispose);

      await controller.run();

      expect(controller.phase, SimulatorPhase.failed);
      expect(controller.failure, contains('local Planner'));
      expect(controller.failureDetail, contains('no specialist tasks ran'));
      expect(controller.tasks, isEmpty);
    },
  );

  test(
    'placement uses fresh monitor memory and thermal observations',
    () async {
      final monitor = _FixedResourceMonitor(
        now: const Duration(seconds: 30),
        observedAt: const Duration(seconds: 30),
        availableBytes: 256 * 1024 * 1024,
        processRssBytes: simulatorMemoryBudgetBytes - 64 * 1024 * 1024,
        thermal: ThermalStatus.severe,
      );
      final controller = OrchestratorSimulatorController(
        resourceMonitor: monitor,
        simulationDelay: Duration.zero,
      );
      addTearDown(controller.dispose);

      await controller.run();

      expect(monitor.refreshCount, greaterThan(0));
      expect(
        monitor.lastSignals,
        containsAll({
          ResourceSignal.memory,
          ResourceSignal.thermal,
          ResourceSignal.connectivity,
        }),
      );
      expect(
        controller.trace.any(
          (entry) =>
              entry.title == 'Placement context sampled' &&
              entry.detail.contains('64 MiB') &&
              entry.detail.contains('thermal: severe'),
        ),
        isTrue,
      );
      expect(controller.phase, SimulatorPhase.waiting);
      expect(
        controller.trace.map((entry) => entry.title),
        isNot(contains('Task started')),
      );

      monitor.update(
        now: const Duration(seconds: 31),
        observedAt: const Duration(seconds: 31),
        availableBytes: 512 * 1024 * 1024,
        processRssBytes: 256 * 1024 * 1024,
        thermal: ThermalStatus.none,
      );
      await controller.retryWaitingPlacement();

      expect(controller.phase, SimulatorPhase.completed);
      expect(
        controller.tasks.every((task) => task.state == TaskState.succeeded),
        isTrue,
      );
      expect(
        controller.trace.where((entry) => entry.title == 'Planning'),
        hasLength(1),
      );
    },
  );

  test(
    'stale or missing memory observations do not claim placement capacity',
    () async {
      final monitor = _FixedResourceMonitor(
        now: const Duration(minutes: 1),
        observedAt: Duration.zero,
        availableBytes: 4 * 1024 * 1024 * 1024,
        processRssBytes: null,
        thermal: ThermalStatus.none,
      );
      final controller = OrchestratorSimulatorController(
        resourceMonitor: monitor,
        simulationDelay: Duration.zero,
      );
      addTearDown(controller.dispose);

      await controller.run();

      expect(
        controller.trace.any(
          (entry) =>
              entry.title == 'Placement context sampled' &&
              entry.detail.contains('0 MiB'),
        ),
        isTrue,
      );
      expect(controller.phase, SimulatorPhase.waiting);
      expect(
        controller.trace.map((entry) => entry.title),
        isNot(contains('Task started')),
      );

      monitor.update(
        now: const Duration(minutes: 1, seconds: 1),
        observedAt: const Duration(minutes: 1, seconds: 1),
        availableBytes: 1024 * 1024 * 1024,
        processRssBytes: 128 * 1024 * 1024,
        thermal: ThermalStatus.none,
      );
      await controller.retryWaitingPlacement();
      expect(controller.phase, SimulatorPhase.completed);
    },
  );

  test('derives available memory from the simulator budget when the platform reports none', () async {
    final monitor = _FixedResourceMonitor(
      now: const Duration(minutes: 3),
      observedAt: const Duration(minutes: 3),
      availableBytes: null,
      processRssBytes: null,
      thermal: ThermalStatus.none,
    );
    final controller = OrchestratorSimulatorController(
      resourceMonitor: monitor,
      simulationDelay: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.run();

    expect(controller.phase, SimulatorPhase.completed);
    expect(
      controller.trace.any(
        (entry) =>
            entry.title == 'Memory estimate' &&
            entry.detail.contains(
              'derived from the 2048 MiB simulator budget',
            ) &&
            entry.detail.contains('no system memory reading'),
      ),
      isTrue,
    );
  });

  test('budget-derived memory subtracts known process RSS', () async {
    final monitor = _FixedResourceMonitor(
      now: const Duration(minutes: 3),
      observedAt: const Duration(minutes: 3),
      availableBytes: null,
      processRssBytes: simulatorMemoryBudgetBytes - 512 * 1024 * 1024,
      thermal: ThermalStatus.none,
    );
    final controller = OrchestratorSimulatorController(
      resourceMonitor: monitor,
      simulationDelay: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.run();

    expect(controller.phase, SimulatorPhase.completed);
    expect(
      controller.trace.any(
        (entry) =>
            entry.title == 'Placement context sampled' &&
            entry.detail.contains('512 MiB'),
      ),
      isTrue,
    );
  });

  test('every advance status maps to an explicit simulator phase', () {
    expect(
      {
        for (final status in WorkflowAdvanceStatus.values)
          status: simulatorPhaseFor(status),
      },
      {
        WorkflowAdvanceStatus.completed: SimulatorPhase.completed,
        WorkflowAdvanceStatus.partial: SimulatorPhase.completed,
        WorkflowAdvanceStatus.abstained: SimulatorPhase.abstained,
        WorkflowAdvanceStatus.cancelled: SimulatorPhase.cancelled,
        WorkflowAdvanceStatus.failed: SimulatorPhase.failed,
        WorkflowAdvanceStatus.timedOut: SimulatorPhase.failed,
        WorkflowAdvanceStatus.needsInput: SimulatorPhase.failed,
        WorkflowAdvanceStatus.waiting: SimulatorPhase.waiting,
        WorkflowAdvanceStatus.progressed: SimulatorPhase.waiting,
        WorkflowAdvanceStatus.readyToFinalize: SimulatorPhase.waiting,
      },
    );
  });

  test('low available memory waits and resumes without replanning', () async {
    final monitor = _FixedResourceMonitor(
      now: const Duration(minutes: 2),
      observedAt: const Duration(minutes: 2),
      availableBytes: 4 * 1024 * 1024,
      processRssBytes: simulatorMemoryBudgetBytes - 64 * 1024 * 1024,
      thermal: ThermalStatus.none,
    );
    final controller = OrchestratorSimulatorController(
      resourceMonitor: monitor,
      simulationDelay: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.run();

    expect(controller.phase, SimulatorPhase.waiting);
    expect(
      controller.trace.any(
        (entry) =>
            entry.title == 'Placement context sampled' &&
            entry.detail.contains('4 MiB') &&
            entry.detail.contains('thermal: nominal'),
      ),
      isTrue,
    );

    monitor.update(
      now: const Duration(minutes: 2, seconds: 1),
      observedAt: const Duration(minutes: 2, seconds: 1),
      availableBytes: 512 * 1024 * 1024,
      processRssBytes: 256 * 1024 * 1024,
      thermal: ThermalStatus.none,
    );
    await controller.retryWaitingPlacement();

    expect(controller.phase, SimulatorPhase.completed);
    expect(
      controller.trace.where((entry) => entry.title == 'Planning'),
      hasLength(1),
    );
  });
}

const _metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);

final class _FakeInference implements SlmInference {
  _FakeInference(this.result);

  final SlmResult result;
  final List<SlmRequest> requests = [];

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    requests.add(request);
    return result;
  }
}

final class _FixedResourceMonitor implements ResourceMonitor {
  _FixedResourceMonitor({
    required Duration now,
    required Duration observedAt,
    required int? availableBytes,
    required int? processRssBytes,
    required ThermalStatus thermal,
    bool? validated = true,
  }) {
    update(
      now: now,
      observedAt: observedAt,
      availableBytes: availableBytes,
      processRssBytes: processRssBytes,
      thermal: thermal,
      validated: validated,
    );
  }

  @override
  late Duration now;
  @override
  late ResourceSnapshot latest;
  int refreshCount = 0;
  Set<ResourceSignal> lastSignals = const {};

  void update({
    required Duration now,
    required Duration observedAt,
    required int? availableBytes,
    required int? processRssBytes,
    required ThermalStatus thermal,
    bool? validated = true,
  }) {
    this.now = now;
    latest = ResourceSnapshot(
      readings: {
        ResourceSignal.memory: ResourceReading<Object>((
          availableBytes: availableBytes,
          thresholdBytes: 128 * 1024 * 1024,
          lowMemory: false,
          processRssBytes: processRssBytes,
        ), observedAt),
        ResourceSignal.power: ResourceReading<Object>((
          batteryPercent: 72,
          charging: false,
          batterySaver: false,
        ), observedAt),
        ResourceSignal.thermal: ResourceReading<Object>(thermal, observedAt),
        ResourceSignal.connectivity: ResourceReading<Object>((
          connected: true,
          networkId: 1,
          validated: validated,
          metered: false,
        ), observedAt),
      },
    );
  }

  @override
  Stream<ResourceChange> get changes => const Stream.empty();

  @override
  Future<ResourceSnapshot> refresh(
    Set<ResourceSignal> signals, {
    Duration maxAge = const Duration(seconds: 15),
  }) async {
    refreshCount++;
    lastSignals = signals;
    return latest;
  }
}
