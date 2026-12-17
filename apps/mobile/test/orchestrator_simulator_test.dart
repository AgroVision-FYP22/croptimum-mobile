import 'package:croptimum_contracts/croptimum_contracts.dart';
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
