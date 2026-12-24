import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'weather_support.dart';

/// A real result from the weather worker, fed by fake HTTP.
Future<TaskOutcome> weatherResult({
  FakeHttp? http,
  List<ObservationSource> sensors = const [],
  String date = '2026-12-19',
  Duration? runAge,
  String taskId = 't1',
}) => workerFor(
  http ?? FakeHttp(),
  sensors: sensors,
  runAge: runAge,
).run(weatherRequest(date: date, taskId: taskId));

TaskRecordSnapshot record(
  String id,
  TaskState state, {
  String operation = 'weather.forecast',
  List<String> dependencies = const [],
}) => TaskRecordSnapshot(
  taskId: id,
  state: state,
  dependencies: dependencies,
  consumedInputs: const [],
  attemptCount: 1,
  activeAttempt: weatherRequest(operation: operation).correlation,
);

WorkflowSnapshot snapshotOf(
  Map<String, TaskOutcome> results, {
  List<TaskRecordSnapshot>? tasks,
  Map<String, ConsumedInputVersion> inputVersions = const {},
}) => WorkflowSnapshot(
  turnId: 'turn-1',
  revision: 1,
  sequence: 1,
  tasks:
      tasks ??
      [
        for (final entry in results.entries)
          record(
            entry.key,
            entry.value.status == TaskResultStatus.partial
                ? TaskState.partial
                : TaskState.succeeded,
          ),
      ],
  acceptedResults: results,
  currentInputVersions: inputVersions,
);

/// A result whose payload type has no renderer.
TaskOutcome adviceResult(String taskId) => TaskOutcome(
  correlation: TaskCorrelation(
    turnId: 'turn-1',
    revision: 1,
    taskId: taskId,
    invocationId: 'invocation-2',
    requestId: 'request-2',
    attempt: 1,
    operationId: const OperationId('soil.assess'),
    implementationId: 'soil.local',
    site: ExecutionSite.local,
    inputDigest: 'digest',
    contractVersion: 1,
    policyVersion: 'policy-1',
  ),
  status: TaskResultStatus.succeeded,
  payload: const TypedValue(type: ValueType('Advice'), value: 'Drain first.'),
  outputDigest: 'out',
  producedAt: testNow,
  implementationVersion: 'soil-1',
);
