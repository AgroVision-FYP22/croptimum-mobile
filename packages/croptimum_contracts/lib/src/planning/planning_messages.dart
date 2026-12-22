import '../agents/operation_spec.dart';
import '../execution/resolved_turn.dart';

/// Data slot made available to a Planner, without exposing storage paths.
class PlanningInput {
  const PlanningInput({
    required this.name,
    required this.type,
    required this.present,
    this.sourceText,
  });

  final String name;
  final ValueType type;
  final bool present;

  /// The farmer's own words the value was read from. Null when it came from
  /// elsewhere, such as a saved field, or when the words are not known.
  final String? sourceText;
}

class PlanningRequest {
  PlanningRequest({
    required this.turn,
    required this.question,
    required this.catalog,
    required List<PlanningInput> inputs,
    required this.locale,
    required this.deadline,
    required this.cancellation,
  }) : inputs = List.unmodifiable(inputs) {
    _requireMatchingTurn(turn, catalog);
  }

  final ResolvedTurn turn;
  final String question;
  final OperationCatalog catalog;
  final List<PlanningInput> inputs;
  final String locale;
  final DateTime deadline;
  final Future<void> cancellation;
}

enum PlannerAction { dispatch, clarify }

enum InputSourceKind { turnInput, taskOutput, absentOptional }

class InputBinding {
  InputBinding({
    required this.sourceKind,
    this.sourceId,
    required this.valueType,
  }) {
    final hasSource = sourceId != null && sourceId!.isNotEmpty;
    if ((sourceKind == InputSourceKind.absentOptional) == hasSource) {
      throw ArgumentError('Input source does not match its binding kind.');
    }
  }

  /// A turn slot or Planner-local task ID; null only for explicit absence.
  /// It is never a path or URL.
  final InputSourceKind sourceKind;
  final String? sourceId;
  final ValueType valueType;
}

class ProposedTask {
  ProposedTask({
    required this.id,
    required this.operationId,
    required Map<String, InputBinding> inputs,
    this.optional = false,
  }) : inputs = Map.unmodifiable(inputs);

  /// Planner-local ID. The runtime assigns its own task identity after validation.
  final String id;
  final OperationId operationId;
  final Map<String, InputBinding> inputs;
  final bool optional;
}

class PlannerProposal {
  PlannerProposal({
    required this.schemaVersion,
    required this.action,
    List<ProposedTask> tasks = const [],
    this.clarificationSlot,
  }) : tasks = List.unmodifiable(tasks);

  final int schemaVersion;
  final PlannerAction action;
  final List<ProposedTask> tasks;
  final String? clarificationSlot;
}

class ValidatePlanRequest {
  ValidatePlanRequest({
    required this.proposal,
    required this.turn,
    required this.catalog,
    required List<PlanningInput> inputs,
  }) : inputs = List.unmodifiable(inputs) {
    _requireMatchingTurn(turn, catalog);
  }

  final PlannerProposal proposal;
  final ResolvedTurn turn;
  final OperationCatalog catalog;
  final List<PlanningInput> inputs;
}

void _requireMatchingTurn(ResolvedTurn turn, OperationCatalog catalog) {
  if (turn.turnId != catalog.turnId ||
      turn.revision != catalog.revision ||
      turn.mode != catalog.mode ||
      turn.policyVersion != catalog.policyVersion) {
    throw ArgumentError(
      'Operation catalog does not belong to the resolved turn.',
    );
  }
}

enum ValidationIssueCode {
  unsupportedVersion,
  unknownOperation,
  operationNotAllowed,
  invalidTaskId,
  duplicateTaskId,
  invalidInputPort,
  missingInput,
  incompatibleInputType,
  invalidReference,
  dependencyCycle,
  graphLimitExceeded,
  invalidActionShape,
  duplicateEquivalentTask,
  malformedProposal,
}

class PlanValidationIssue {
  const PlanValidationIssue({
    required this.code,
    required this.path,
    this.taskId,
    this.detail,
  });

  final ValidationIssueCode code;
  final String path;
  final String? taskId;
  final String? detail;
}

class ValidatedTask {
  ValidatedTask({
    required this.id,
    required this.operationId,
    required Map<String, InputBinding> inputs,
    required List<String> dependencies,
    required this.optional,
  }) : inputs = Map.unmodifiable(inputs),
       dependencies = List.unmodifiable(dependencies);

  final String id;
  final OperationId operationId;
  final Map<String, InputBinding> inputs;
  final List<String> dependencies;
  final bool optional;
}

class ValidatedPlan {
  ValidatedPlan({
    required this.turn,
    required this.catalogVersion,
    required List<ValidatedTask> tasks,
  }) : tasks = List.unmodifiable(tasks) {
    if (turn.coordinator != TurnCoordinator.mobile) {
      throw ArgumentError(
        'A phone-owned plan requires the mobile coordinator.',
      );
    }
    if (catalogVersion < 1) {
      throw ArgumentError.value(catalogVersion, 'catalogVersion');
    }
  }

  final ResolvedTurn turn;
  final int catalogVersion;
  final List<ValidatedTask> tasks;
}

enum PlanValidationStatus { valid, needsInput, invalid }

class PlanValidationResult {
  PlanValidationResult({
    required this.status,
    this.plan,
    List<String> missingInputs = const [],
    List<PlanValidationIssue> issues = const [],
  }) : missingInputs = List.unmodifiable(missingInputs),
       issues = List.unmodifiable(issues) {
    final consistent = switch (status) {
      PlanValidationStatus.valid =>
        plan != null && issues.isEmpty && missingInputs.isEmpty,
      PlanValidationStatus.needsInput =>
        plan == null && missingInputs.isNotEmpty && issues.isEmpty,
      PlanValidationStatus.invalid =>
        plan == null && issues.isNotEmpty && missingInputs.isEmpty,
    };
    if (!consistent) {
      throw ArgumentError('Validation result fields do not match status.');
    }
  }

  final PlanValidationStatus status;
  final ValidatedPlan? plan;
  final List<String> missingInputs;
  final List<PlanValidationIssue> issues;
}
