import 'dart:math' as math;

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

/// Deterministically validates an untrusted Planner proposal before dispatch.
class PlanValidator {
  PlanValidator({
    this.maxTasks = defaultMaxPlanTasks,
    this.maxDependencyDepth = defaultMaxPlanDependencyDepth,
  }) {
    if (maxTasks < 1 || maxDependencyDepth < 1) {
      throw ArgumentError('Plan limits must be positive.');
    }
  }

  final int maxTasks;
  final int maxDependencyDepth;

  PlanValidationResult validate(ValidatePlanRequest request) {
    final proposal = request.proposal;
    final issues = <PlanValidationIssue>[];
    final missingInputs = <String>{};

    if (proposal.schemaVersion != 1) {
      issues.add(
        const PlanValidationIssue(
          code: ValidationIssueCode.unsupportedVersion,
          path: r'$.schemaVersion',
        ),
      );
    }

    if (proposal.action == PlannerAction.clarify) {
      _validateClarification(request, issues, missingInputs);
      return _result(request, issues, missingInputs);
    }

    if (proposal.clarificationSlot != null || proposal.tasks.isEmpty) {
      issues.add(
        const PlanValidationIssue(
          code: ValidationIssueCode.invalidActionShape,
          path: r'$.action',
        ),
      );
    }
    if (proposal.tasks.length > maxTasks) {
      issues.add(
        PlanValidationIssue(
          code: ValidationIssueCode.graphLimitExceeded,
          path: r'$.tasks',
          detail: 'Maximum task count is $maxTasks.',
        ),
      );
    }

    final inputSlots = {for (final input in request.inputs) input.name: input};
    if (inputSlots.length != request.inputs.length) {
      issues.add(
        const PlanValidationIssue(
          code: ValidationIssueCode.malformedProposal,
          path: r'$.inputs',
          detail: 'The validation context contains duplicate input slots.',
        ),
      );
    }

    final operations = {
      for (final operation in request.catalog.operations)
        operation.id: operation,
    };
    final tasksById = <String, ProposedTask>{};
    final taskIndexes = <String, int>{};
    var hasMandatoryTask = false;
    for (var index = 0; index < proposal.tasks.length; index++) {
      final task = proposal.tasks[index];
      final path = '\$.tasks[$index]';
      if (!_isValidTaskId(task.id)) {
        issues.add(
          PlanValidationIssue(
            code: ValidationIssueCode.invalidTaskId,
            path: '$path.id',
            taskId: task.id,
          ),
        );
      }
      if (tasksById.containsKey(task.id)) {
        issues.add(
          PlanValidationIssue(
            code: ValidationIssueCode.duplicateTaskId,
            path: '$path.id',
            taskId: task.id,
          ),
        );
      } else {
        tasksById[task.id] = task;
        taskIndexes[task.id] = index;
      }
      hasMandatoryTask = hasMandatoryTask || !task.optional;
      if (!operations.containsKey(task.operationId)) {
        issues.add(
          PlanValidationIssue(
            code: ValidationIssueCode.operationNotAllowed,
            path: '$path.operationId',
            taskId: task.id,
          ),
        );
      }
    }
    if (!hasMandatoryTask) {
      issues.add(
        const PlanValidationIssue(
          code: ValidationIssueCode.invalidActionShape,
          path: r'$.tasks',
          detail: 'A dispatched plan needs at least one mandatory task.',
        ),
      );
    }

    final dependencies = <String, Set<String>>{
      for (final taskId in tasksById.keys) taskId: <String>{},
    };
    final equivalentTasks = <String, String>{};
    for (final entry in tasksById.entries) {
      final taskId = entry.key;
      final task = entry.value;
      final index = taskIndexes[taskId]!;
      final path = '\$.tasks[$index]';
      final operation = operations[task.operationId];
      if (operation == null) continue;

      final declaredPorts = {
        for (final port in operation.inputs) port.name: port,
      };
      for (final portName in task.inputs.keys) {
        if (!declaredPorts.containsKey(portName)) {
          issues.add(
            PlanValidationIssue(
              code: ValidationIssueCode.invalidInputPort,
              path: '$path.inputs.$portName',
              taskId: taskId,
            ),
          );
        }
      }
      for (final port in operation.inputs) {
        final binding = task.inputs[port.name];
        if (binding == null) {
          issues.add(
            PlanValidationIssue(
              code: ValidationIssueCode.missingInput,
              path: '$path.inputs.${port.name}',
              taskId: taskId,
              detail: 'Every declared port needs an explicit binding.',
            ),
          );
          continue;
        }
        if (binding.valueType != port.type) {
          issues.add(
            PlanValidationIssue(
              code: ValidationIssueCode.incompatibleInputType,
              path: '$path.inputs.${port.name}',
              taskId: taskId,
            ),
          );
          continue;
        }

        switch (binding.sourceKind) {
          case InputSourceKind.absentOptional:
            if (port.required) {
              issues.add(
                PlanValidationIssue(
                  code: ValidationIssueCode.missingInput,
                  path: '$path.inputs.${port.name}',
                  taskId: taskId,
                  detail: 'Required input cannot be marked absent.',
                ),
              );
            }
            break;
          case InputSourceKind.turnInput:
            final input = inputSlots[binding.sourceId];
            if (input == null || input.type != port.type) {
              issues.add(
                PlanValidationIssue(
                  code: ValidationIssueCode.invalidReference,
                  path: '$path.inputs.${port.name}',
                  taskId: taskId,
                ),
              );
            } else if (!input.present) {
              if (port.required) {
                missingInputs.add(input.name);
              } else {
                issues.add(
                  PlanValidationIssue(
                    code: ValidationIssueCode.invalidReference,
                    path: '$path.inputs.${port.name}',
                    taskId: taskId,
                    detail: 'Use explicit optional absence for an absent slot.',
                  ),
                );
              }
            }
            break;
          case InputSourceKind.taskOutput:
            final sourceId = binding.sourceId!;
            final source = tasksById[sourceId];
            if (source == null || sourceId == taskId) {
              issues.add(
                PlanValidationIssue(
                  code: ValidationIssueCode.invalidReference,
                  path: '$path.inputs.${port.name}',
                  taskId: taskId,
                ),
              );
              continue;
            }
            final sourceOperation = operations[source.operationId];
            if (sourceOperation == null ||
                sourceOperation.outputType != binding.valueType) {
              issues.add(
                PlanValidationIssue(
                  code: ValidationIssueCode.incompatibleInputType,
                  path: '$path.inputs.${port.name}',
                  taskId: taskId,
                ),
              );
            }
            if (!task.optional && source.optional) {
              issues.add(
                PlanValidationIssue(
                  code: ValidationIssueCode.invalidReference,
                  path: '$path.inputs.${port.name}',
                  taskId: taskId,
                  detail: 'A mandatory task cannot depend on an optional task.',
                ),
              );
            }
            dependencies[taskId]!.add(sourceId);
            break;
        }
      }

      final signature = _taskSignature(task);
      final prior = equivalentTasks[signature];
      if (prior != null) {
        issues.add(
          PlanValidationIssue(
            code: ValidationIssueCode.duplicateEquivalentTask,
            path: path,
            taskId: taskId,
            detail: 'Equivalent to task $prior.',
          ),
        );
      } else {
        equivalentTasks[signature] = taskId;
      }
    }

    _validateAcyclicDepth(dependencies, issues);
    return _result(request, issues, missingInputs, dependencies: dependencies);
  }

  void _validateClarification(
    ValidatePlanRequest request,
    List<PlanValidationIssue> issues,
    Set<String> missingInputs,
  ) {
    final proposal = request.proposal;
    final slotName = proposal.clarificationSlot;
    if (proposal.tasks.isNotEmpty || slotName == null || slotName.isEmpty) {
      issues.add(
        const PlanValidationIssue(
          code: ValidationIssueCode.invalidActionShape,
          path: r'$.action',
        ),
      );
      return;
    }
    final slots = request.inputs.where((input) => input.name == slotName);
    if (slots.length != 1 || slots.single.present) {
      issues.add(
        PlanValidationIssue(
          code: ValidationIssueCode.invalidReference,
          path: r'$.clarificationSlot',
          detail: 'Clarification must refer to one known, missing input slot.',
        ),
      );
      return;
    }
    missingInputs.add(slotName);
  }

  void _validateAcyclicDepth(
    Map<String, Set<String>> dependencies,
    List<PlanValidationIssue> issues,
  ) {
    final colors = <String, int>{};
    final depths = <String, int>{};
    var cycleFound = false;

    int visit(String taskId) {
      final color = colors[taskId] ?? 0;
      if (color == 1) {
        cycleFound = true;
        return 0;
      }
      if (color == 2) return depths[taskId]!;
      colors[taskId] = 1;
      var depth = 1;
      for (final dependency in dependencies[taskId] ?? const <String>{}) {
        if (!dependencies.containsKey(dependency)) continue;
        depth = math.max(depth, 1 + visit(dependency)).toInt();
      }
      colors[taskId] = 2;
      depths[taskId] = depth;
      return depth;
    }

    for (final taskId in dependencies.keys) {
      visit(taskId);
    }
    if (cycleFound) {
      issues.add(
        const PlanValidationIssue(
          code: ValidationIssueCode.dependencyCycle,
          path: r'$.tasks',
        ),
      );
    }
    if (depths.values.any((depth) => depth > maxDependencyDepth)) {
      issues.add(
        PlanValidationIssue(
          code: ValidationIssueCode.graphLimitExceeded,
          path: r'$.tasks',
          detail: 'Maximum dependency depth is $maxDependencyDepth.',
        ),
      );
    }
  }

  PlanValidationResult _result(
    ValidatePlanRequest request,
    List<PlanValidationIssue> issues,
    Set<String> missingInputs, {
    Map<String, Set<String>>? dependencies,
  }) {
    if (issues.isNotEmpty) {
      return PlanValidationResult(
        status: PlanValidationStatus.invalid,
        issues: issues,
      );
    }
    if (missingInputs.isNotEmpty) {
      return PlanValidationResult(
        status: PlanValidationStatus.needsInput,
        missingInputs: missingInputs.toList()..sort(),
      );
    }
    final tasks = request.proposal.tasks
        .map(
          (task) => ValidatedTask(
            id: task.id,
            operationId: task.operationId,
            inputs: task.inputs,
            dependencies: (dependencies?[task.id] ?? const <String>{}).toList()
              ..sort(),
            optional: task.optional,
          ),
        )
        .toList(growable: false);
    return PlanValidationResult(
      status: PlanValidationStatus.valid,
      plan: ValidatedPlan(
        turn: request.turn,
        catalogVersion: request.catalog.version,
        tasks: tasks,
      ),
    );
  }

  bool _isValidTaskId(String id) => RegExp(planTaskIdPattern).hasMatch(id);

  String _taskSignature(ProposedTask task) {
    final bindings = task.inputs.entries.toList()
      ..sort((left, right) => left.key.compareTo(right.key));
    return [
      task.operationId.value,
      for (final entry in bindings)
        '${entry.key}:${entry.value.sourceKind.name}:${entry.value.sourceId ?? ''}:${entry.value.valueType.value}',
    ].join('|');
  }
}
