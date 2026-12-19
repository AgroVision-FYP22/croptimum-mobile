import 'package:croptimum_contracts/croptimum_contracts.dart';

ResolvedTurn mobileTurn({int revision = 1}) => ResolvedTurn(
  turnId: 'turn-1',
  revision: revision,
  mode: ExecutionMode.mobile,
  coordinator: TurnCoordinator.mobile,
  allowedSites: const {ExecutionSite.local},
  permissions: const ExecutionPermissions(),
  policyVersion: 'policy-1',
);

OperationCatalog catalogFor(ResolvedTurn turn) => OperationCatalog(
  turnId: turn.turnId,
  revision: turn.revision,
  mode: turn.mode,
  policyVersion: turn.policyVersion,
  version: 1,
  operations: [
    OperationSpec(
      id: const OperationId('weather.forecast'),
      summary: 'Forecast rainfall for a date.',
      inputs: const [
        InputPortSpec(name: 'date', type: ValueType('Date'), required: true),
      ],
      outputType: const ValueType('Forecast'),
      contractVersion: 1,
    ),
    OperationSpec(
      id: const OperationId('soil.assess'),
      summary: 'Assess field preparation using forecast.',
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
    OperationSpec(
      id: const OperationId('disease.lookup'),
      summary: 'Look up a crop disease.',
      inputs: const [
        InputPortSpec(name: 'crop', type: ValueType('Crop'), required: true),
        InputPortSpec(name: 'topic', type: ValueType('Topic'), required: true),
      ],
      outputType: const ValueType('Advice'),
      contractVersion: 1,
    ),
  ],
);

List<PlanningInput> planningInputs({
  bool datePresent = true,
  bool cropPresent = true,
  bool topicPresent = true,
}) => [
  PlanningInput(
    name: 'date',
    type: const ValueType('Date'),
    present: datePresent,
  ),
  PlanningInput(
    name: 'crop',
    type: const ValueType('Crop'),
    present: cropPresent,
  ),
  PlanningInput(
    name: 'topic',
    type: const ValueType('Topic'),
    present: topicPresent,
  ),
];

ValidatedPlan validatedPlan({int revision = 1}) {
  final turn = mobileTurn(revision: revision);
  return ValidatedPlan(
    turn: turn,
    catalogVersion: 1,
    tasks: [
      ValidatedTask(
        id: 'weather',
        operationId: const OperationId('weather.forecast'),
        inputs: {
          'date': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'date',
            valueType: const ValueType('Date'),
          ),
        },
        dependencies: const [],
        optional: false,
      ),
      ValidatedTask(
        id: 'soil',
        operationId: const OperationId('soil.assess'),
        inputs: {
          'crop': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'crop',
            valueType: const ValueType('Crop'),
          ),
          'forecast': InputBinding(
            sourceKind: InputSourceKind.taskOutput,
            sourceId: 'weather',
            valueType: const ValueType('Forecast'),
          ),
        },
        dependencies: const ['weather'],
        optional: false,
      ),
      ValidatedTask(
        id: 'disease',
        operationId: const OperationId('disease.lookup'),
        inputs: {
          'crop': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'crop',
            valueType: const ValueType('Crop'),
          ),
          'topic': InputBinding(
            sourceKind: InputSourceKind.turnInput,
            sourceId: 'topic',
            valueType: const ValueType('Topic'),
          ),
        },
        dependencies: const [],
        optional: false,
      ),
    ],
  );
}

WorkflowSnapshot snapshotFor(
  ValidatedPlan plan, {
  Map<String, TaskState> states = const {},
  Map<String, TaskOutcome> results = const {},
  int sequence = 0,
}) => WorkflowSnapshot(
  turnId: plan.turn.turnId,
  revision: plan.turn.revision,
  sequence: sequence,
  tasks: [
    for (final task in plan.tasks)
      TaskRecordSnapshot(
        taskId: task.id,
        state: states[task.id] ?? TaskState.pending,
        dependencies: task.dependencies,
        consumedInputs: results[task.id]?.reads ?? const [],
        attemptCount: results.containsKey(task.id) ? 1 : 0,
        activeResultRevision: results[task.id]?.correlation.revision,
      ),
  ],
  acceptedResults: results,
);

TaskCorrelation correlationFor(
  ValidatedPlan plan,
  String taskId, {
  int revision = 1,
  int attempt = 1,
  String implementationId = 'local-worker',
  String inputDigest = 'digest',
}) => TaskCorrelation(
  turnId: plan.turn.turnId,
  revision: revision,
  taskId: taskId,
  invocationId: '$taskId-invocation-$attempt',
  requestId: '$taskId-request-$attempt',
  attempt: attempt,
  operationId: plan.tasks.firstWhere((task) => task.id == taskId).operationId,
  implementationId: implementationId,
  site: ExecutionSite.local,
  inputDigest: inputDigest,
  contractVersion: 1,
  policyVersion: plan.turn.policyVersion,
);

TaskOutcome succeededResult(
  ValidatedPlan plan,
  String taskId, {
  int revision = 1,
  List<ConsumedInputVersion> reads = const [],
  String implementationVersion = '1.0',
}) {
  final task = plan.tasks.firstWhere((task) => task.id == taskId);
  final output = catalogFor(plan.turn).operation(task.operationId)!.outputType;
  return TaskOutcome(
    correlation: correlationFor(plan, taskId, revision: revision),
    status: TaskResultStatus.succeeded,
    payload: TypedValue(type: output, value: 'result:$taskId'),
    reads: reads,
    outputDigest: 'sha256:result:$taskId',
    producedAt: DateTime.utc(2026, 12, 16, 8),
    implementationVersion: implementationVersion,
  );
}
