import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'task_failure.dart';

/// The most tasks one cloud plan may have, and the longest question of one.
const maxCloudPlanTasks = 8;
const _maxQuestionLength = 2000;

/// One task the cloud proposes. It is untrusted until the plan is validated.
final class CloudPlanTask {
  CloudPlanTask({
    required this.id,
    required this.operation,
    required this.question,
    Set<String> dependsOn = const {},
  }) : dependsOn = Set.unmodifiable(dependsOn);

  final String id;
  final OperationId operation;

  /// What this task must answer, in the Planner's words.
  final String question;

  /// Ids of other tasks in the same plan.
  final Set<String> dependsOn;
}

/// What the cloud Planner made of a question.
sealed class CloudPlan {
  const CloudPlan({required this.emergency});

  /// Whether the server's safety check found a person in danger.
  final bool emergency;
}

final class CloudPlanTasks extends CloudPlan {
  CloudPlanTasks(List<CloudPlanTask> tasks, {super.emergency = false})
    : tasks = List.unmodifiable(tasks);

  final List<CloudPlanTask> tasks;
}

/// The farmer must first give [input], such as `crop`.
final class CloudPlanNeedsInput extends CloudPlan {
  const CloudPlanNeedsInput(this.input, {super.emergency = false});

  final String input;
}

/// No operation the phone offered fits the question.
final class CloudPlanDeclined extends CloudPlan {
  const CloudPlanDeclined({super.emergency = false});
}

/// A readable reply: the plan, or why there is none.
typedef ReadPlan = ({CloudPlan? plan, TaskFailureCode? error});

/// Reads a 200 reply, or throws [CloudFailure] with `badResult` when it is not
/// an acceptable answer to the request named here. Only [operations] may be
/// planned and only [inputs] asked for. Fields this app does not know are
/// ignored.
ReadPlan readPlanReply(
  List<int> body, {
  required String turnId,
  required int revision,
  required String requestId,
  required Set<OperationId> operations,
  required Set<String> inputs,
}) {
  try {
    final json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    if (json['v'] != 1 ||
        json['turnId'] != turnId ||
        json['revision'] != revision ||
        json['requestId'] != requestId) {
      throw const CloudFailure(
        TaskFailureCode.badResult,
        'The reply answers another request.',
      );
    }
    final outcomes = [
      for (final key in const ['tasks', 'missing', 'declined', 'error'])
        if (json[key] != null) key,
    ];
    if (outcomes.length != 1) throw _unreadable;
    if (outcomes.single == 'error') {
      final code = (json['error']! as Map<String, Object?>)['code'];
      final known = TaskErrorCode.values.firstWhere((c) => c.wireName == code);
      return (plan: null, error: TaskFailureCode.values.byName(known.name));
    }
    final emergency = json['emergency'] as bool? ?? false;
    final plan = switch (outcomes.single) {
      'tasks' => CloudPlanTasks(
        _tasks(json['tasks']! as List<Object?>, operations),
        emergency: emergency,
      ),
      'missing' when inputs.contains(json['missing']) => CloudPlanNeedsInput(
        json['missing']! as String,
        emergency: emergency,
      ),
      'declined' when json['declined'] == true => CloudPlanDeclined(
        emergency: emergency,
      ),
      _ => throw _unreadable,
    };
    return (plan: plan, error: null);
  } on CloudFailure {
    rethrow;
  } catch (_) {
    // A wrong shape arrives as an Error from a cast.
    throw _unreadable;
  }
}

List<CloudPlanTask> _tasks(List<Object?> json, Set<OperationId> operations) {
  if (json.isEmpty || json.length > maxCloudPlanTasks) throw _unreadable;
  final tasks = [
    for (final task in json.cast<Map<String, Object?>>())
      CloudPlanTask(
        id: task['id']! as String,
        operation: OperationId(task['op']! as String),
        question: (task['question']! as String).trim(),
        dependsOn: (task['dependsOn'] as List? ?? const [])
            .cast<String>()
            .toSet(),
      ),
  ];
  final ids = {for (final task in tasks) task.id};
  final sound =
      ids.length == tasks.length &&
      tasks.every(
        (task) =>
            RegExp(r'^t[1-8]$').hasMatch(task.id) &&
            operations.contains(task.operation) &&
            task.question.isNotEmpty &&
            task.question.length <= _maxQuestionLength &&
            !task.dependsOn.contains(task.id) &&
            ids.containsAll(task.dependsOn),
      );
  if (!sound) throw _unreadable;
  return tasks;
}

const _unreadable = CloudFailure(
  TaskFailureCode.badResult,
  'The reply could not be read.',
);
