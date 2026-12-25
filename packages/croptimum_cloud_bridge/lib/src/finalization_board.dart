import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'task_body.dart';

/// Gap codes the server accepts.
final _gapCode = RegExp(r'^[a-z]+\.[a-z_]+$');

/// The tasks of one turn in the wire form of `POST /edge/finalizations`: what
/// each was asked, and either the result the phone accepted or why there is
/// none. Nothing here depends on which agent a task belongs to.
///
/// A result is written as it was received: every finding with its text
/// unchanged, and of each source only the fields the wire knows. A photo and
/// its reference are never written.
List<Map<String, Object?>> boardTasks({
  required WorkflowSnapshot snapshot,
  required ValidatedPlan plan,
  required Map<String, TypedValue> turnInputs,
  required Map<String, ValueCodec> codecs,
}) {
  final records = {for (final record in snapshot.tasks) record.taskId: record};

  /// The result of [taskId], if the phone accepted one.
  TaskOutcome? accepted(String taskId) => switch (records[taskId]?.state) {
    TaskState.succeeded ||
    TaskState.partial => snapshot.acceptedResults[taskId],
    _ => null,
  };

  Map<String, Object?> task(ValidatedTask task) {
    final inputs = <String, Object?>{};
    for (final MapEntry(key: port, value: binding) in task.inputs.entries) {
      final value = switch (binding.sourceKind) {
        InputSourceKind.turnInput => turnInputs[binding.sourceId],
        InputSourceKind.taskOutput => accepted(binding.sourceId!)?.payload,
        InputSourceKind.absentOptional => null,
      };
      if (value == null || value.type == photoInputType) continue;
      inputs[port] = TaskBody.wireInput(value, codecs).toJson();
    }
    final result = accepted(task.id);
    return {
      'taskId': task.id,
      'op': task.operationId.value,
      'dependsOn': task.dependencies,
      'inputs': inputs,
      if (result != null)
        'result': _result(result, codecs)
      else
        'gap': _gap(task, records[task.id], snapshot),
    };
  }

  return [for (final planned in plan.tasks) task(planned)];
}

Map<String, Object?> _result(
  TaskOutcome outcome,
  Map<String, ValueCodec> codecs,
) {
  final correlation = outcome.correlation;
  final wire = Correlation(
    turnId: correlation.turnId,
    revision: correlation.revision,
    taskId: correlation.taskId,
    attempt: correlation.attempt,
    requestId: correlation.requestId,
    op: correlation.operationId.value,
    site: correlation.site,
    implId: correlation.implementationId,
  );
  TaskPayload? payload;
  if (outcome.payload case final typed?) {
    final json = codecs[typed.type.value]?.encode(typed.value);
    if (json is! Map<String, Object?>) {
      throw ArgumentError('A result has no wire form.');
    }
    payload = EncodedPayload(typed.type.value, json);
  }
  final gaps = [
    for (final gap in outcome.gaps) _code(correlation.operationId, gap),
  ];
  final producedAt = outcome.producedAt.toUtc();
  final result = gaps.isEmpty
      ? TaskResult.ok(
          correlation: wire,
          payload: payload,
          findings: outcome.findings,
          evidence: outcome.evidence,
          producedAt: producedAt,
          implementationVersion: outcome.implementationVersion,
        )
      : TaskResult.partial(
          correlation: wire,
          payload: payload,
          findings: outcome.findings,
          evidence: outcome.evidence,
          gaps: gaps,
          producedAt: producedAt,
          implementationVersion: outcome.implementationVersion,
        );
  return result.toJson();
}

/// Why a task has no result, as a code. A reason in words is never sent: it
/// could hold anything.
String _gap(
  ValidatedTask task,
  TaskRecordSnapshot? record,
  WorkflowSnapshot snapshot,
) {
  final failure = snapshot.acceptedResults[task.id]?.failure?.code;
  return _code(
    task.operationId,
    failure != null
        ? TaskErrorCode.values.byName(failure.name).wireName
        : record?.state.name ?? 'missing',
  );
}

/// [code] as `agent.code`, taking the agent from [operation] when it names none.
String _code(OperationId operation, String code) {
  if (_gapCode.hasMatch(code)) return code;
  final agent = operation.value.split('.').first;
  final name = code.toLowerCase().replaceAll(RegExp('[^a-z_]'), '_');
  return '$agent.$name';
}
