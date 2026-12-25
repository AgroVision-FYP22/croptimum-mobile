import 'package:croptimum_agents/croptimum_agents.dart' show questionValueType;
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'turn_inputs/turn_inputs.dart';

/// Has the cloud propose the plan of a phone-owned turn. Only the names of the
/// inputs are sent, with the question and, when shared, the crop.
///
/// The proposal is as untrusted as the phone Planner's: the caller validates
/// it, against [inputs].
class CloudPlanner implements Planner {
  CloudPlanner({
    required this.client,
    required this._inputs,
    required this.today,
    required this.requestId,
    this.onLostLink,
  });

  final CloudPlanClient client;

  /// The phone's date, `YYYY-MM-DD`.
  final String today;
  final String requestId;

  /// Asked when the connection was lost: true once the same request may be
  /// sent again.
  final Future<bool> Function(DateTime until, Future<void> cancellation)?
  onLostLink;

  /// The turn's inputs, with the question of each planned task once there is
  /// a plan.
  TurnInputs get inputs => _inputs;
  TurnInputs _inputs;

  /// Why the request failed, or null.
  TaskFailureCode? get failure => _failure;
  TaskFailureCode? _failure;

  /// What the server's safety check found, or null when it did not reply.
  bool? get emergency => _emergency;
  bool? _emergency;

  @override
  Future<PlannerProposal> propose(PlanningRequest request) async {
    final CloudPlan plan;
    try {
      plan = await _ask(request);
    } on CloudFailure catch (failure) {
      _failure = failure.code;
      throw PlannerException(switch (failure.code) {
        TaskFailureCode.cancelled => PlannerFailureCode.cancelled,
        TaskFailureCode.timeout => PlannerFailureCode.deadlineExceeded,
        TaskFailureCode.badResult => PlannerFailureCode.invalidResponse,
        _ => PlannerFailureCode.inferenceFailed,
      });
    }
    _emergency = plan.emergency;
    return switch (plan) {
      CloudPlanNeedsInput(:final input) => PlannerProposal(
        schemaVersion: 1,
        action: PlannerAction.clarify,
        clarificationSlot: input,
      ),
      CloudPlanDeclined() => throw const PlannerException(
        PlannerFailureCode.unsupportedRequest,
      ),
      CloudPlanTasks(:final tasks) => _proposal(tasks, request),
    };
  }

  Future<CloudPlan> _ask(PlanningRequest request) async {
    final until = request.deadline;
    final crop = request.turn.permissions.shareCropContext
        ? _inputs.values[turnSlotCrop]?.value
        : null;
    Future<CloudPlan> send() => client.plan(
      turnId: request.turn.turnId,
      revision: request.turn.revision,
      requestId: requestId,
      question: request.question,
      locale: request.locale,
      today: today,
      crop: crop is String ? crop : null,
      present: {
        for (final slot in request.inputs)
          if (slot.present) slot.name,
      },
      askable: {for (final slot in request.inputs) slot.name},
      operations: {for (final spec in request.catalog.operations) spec.id},
      // The client waits a little past the deadline it is given.
      deadline: until.toUtc().subtract(cloudReplyGrace),
      cancellation: request.cancellation,
    );
    try {
      return await send();
    } on CloudFailure catch (failure) {
      if (failure.code != TaskFailureCode.network ||
          !await (onLostLink?.call(until, request.cancellation) ??
              Future.value(false))) {
        rethrow;
      }
      return send();
    }
  }

  /// Binds each task's ports from its operation, merging tasks that then do
  /// the same work.
  PlannerProposal _proposal(
    List<CloudPlanTask> planned,
    PlanningRequest request,
  ) {
    final specs = {
      for (final spec in request.catalog.operations) spec.id: spec,
    };
    final operations = {for (final task in planned) task.id: task.operation};
    final questions = <String, String>{};
    final bindings = <String, Map<String, InputBinding>>{};
    for (final task in planned) {
      bindings[task.id] = {
        for (final port in specs[task.operation]!.inputs)
          port.name: _bind(
            port,
            task,
            request,
            questions,
            (id) => specs[operations[id]]!.outputType,
          ),
      };
    }

    final same = <String, String>{};
    String kept(String id) => same[id] ?? id;
    String signature(CloudPlanTask task) => [
      task.operation.value,
      for (final MapEntry(key: port, value: binding)
          in bindings[task.id]!.entries)
        '$port:${binding.sourceKind.name}:${switch (binding.sourceKind) {
          InputSourceKind.taskOutput => kept(binding.sourceId!),
          _ => questions[binding.sourceId] ?? binding.sourceId,
        }}',
    ].join('|');
    // Merging one pair can make the tasks that use it equal too.
    var merged = true;
    while (merged) {
      merged = false;
      final first = <String, String>{};
      for (final task in planned) {
        if (same.containsKey(task.id)) continue;
        final other = first.putIfAbsent(signature(task), () => task.id);
        if (other == task.id) continue;
        for (final id in [...same.keys]) {
          if (same[id] == task.id) same[id] = other;
        }
        same[task.id] = other;
        merged = true;
      }
    }

    final tasks = [
      for (final task in planned)
        if (!same.containsKey(task.id))
          ProposedTask(
            id: task.id,
            operationId: task.operation,
            inputs: {
              for (final MapEntry(key: port, value: binding)
                  in bindings[task.id]!.entries)
                port: binding.sourceKind == InputSourceKind.taskOutput
                    ? InputBinding(
                        sourceKind: InputSourceKind.taskOutput,
                        sourceId: kept(binding.sourceId!),
                        valueType: binding.valueType,
                      )
                    : binding,
            },
          ),
    ];
    final used = {
      for (final task in tasks)
        for (final binding in task.inputs.values) ?binding.sourceId,
    };
    _inputs = _inputs.adding({
      for (final MapEntry(key: name, value: text) in questions.entries)
        if (used.contains(name))
          name: TypedValue(type: questionValueType, value: text),
    });
    return PlannerProposal(
      schemaVersion: 1,
      action: PlannerAction.dispatch,
      tasks: tasks,
    );
  }

  static InputBinding _bind(
    InputPortSpec port,
    CloudPlanTask task,
    PlanningRequest request,
    Map<String, String> questions,
    ValueType Function(String taskId) outputOf,
  ) {
    InputBinding from(InputSourceKind kind, [String? source]) =>
        InputBinding(sourceKind: kind, sourceId: source, valueType: port.type);

    if (port.type == questionValueType) {
      // Ids are `t1` to `t8`, as the reply reader checks.
      final name = 'planQuestion${task.id.substring(1)}';
      questions[name] = task.question;
      return from(InputSourceKind.turnInput, name);
    }
    for (final other in task.dependsOn) {
      if (outputOf(other) == port.type) {
        return from(InputSourceKind.taskOutput, other);
      }
    }
    final slot = request.inputs
        .where((input) => input.type == port.type)
        .firstOrNull;
    // An absent required input is bound, so that the farmer is asked for it.
    if (slot != null && (slot.present || port.required)) {
      return from(InputSourceKind.turnInput, slot.name);
    }
    if (!port.required) return from(InputSourceKind.absentOptional);
    throw const PlannerException(PlannerFailureCode.invalidResponse);
  }
}
