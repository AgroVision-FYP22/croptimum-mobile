import '../execution/resolved_turn.dart';
import '../execution/execution_mode.dart';

/// Stable logical type name used to connect operation ports.
extension type const ValueType(String value) {}

/// Stable operation identifier, for example `weather.forecast`.
extension type const OperationId(String value) {}

class InputPortSpec {
  const InputPortSpec({
    required this.name,
    required this.type,
    required this.required,
    this.privacyClass = 'public',
  });

  final String name;
  final ValueType type;
  final bool required;
  final String privacyClass;
}

/// How an operation reads in the list a Planner's model chooses from.
///
/// It is separate from [OperationSpec.summary], because a small model is
/// sensitive to this wording. [name] is one lower-case word, unique in the app.
final class PlannerLabel {
  const PlannerLabel({required this.name, required this.description});

  final String name;
  final String description;
}

/// Logical operation contract presented to the Planner and Validator.
class OperationSpec {
  OperationSpec({
    required this.id,
    required this.summary,
    required List<InputPortSpec> inputs,
    required this.outputType,
    required this.contractVersion,
    Set<String> locales = const {},
    this.plannerLabel,
  }) : inputs = List.unmodifiable(inputs),
       locales = Set.unmodifiable(locales) {
    if (id.value.isEmpty) throw ArgumentError.value(id, 'id');
    if (summary.trim().isEmpty) throw ArgumentError.value(summary, 'summary');
    if (contractVersion < 1) {
      throw ArgumentError.value(contractVersion, 'contractVersion');
    }
    final names = this.inputs.map((port) => port.name).toSet();
    if (names.length != this.inputs.length ||
        names.any((name) => name.isEmpty)) {
      throw ArgumentError(
        'Operation input port names must be unique and non-empty.',
      );
    }
  }

  final OperationId id;
  final String summary;
  final List<InputPortSpec> inputs;
  final ValueType outputType;
  final int contractVersion;
  final Set<String> locales;

  /// Null when the model cannot choose this operation.
  final PlannerLabel? plannerLabel;
}

/// One implementation of an operation registered at a particular site.
class ImplementationDescriptor {
  ImplementationDescriptor({
    required this.implementationId,
    required this.operationId,
    required this.site,
    required this.contractVersion,
    required this.implementationVersion,
    Set<String> requiredAssets = const {},
    Set<String> supportedLocales = const {},
    Set<String> privacyClasses = const {},
    this.supportsCancellation = true,
    this.coverageProfileId,
    this.resourceProfileId,
  }) : requiredAssets = Set.unmodifiable(requiredAssets),
       supportedLocales = Set.unmodifiable(supportedLocales),
       privacyClasses = Set.unmodifiable(privacyClasses) {
    if (implementationId.isEmpty || implementationVersion.isEmpty) {
      throw ArgumentError(
        'Implementation identity and version must be non-empty.',
      );
    }
    if (contractVersion < 1) {
      throw ArgumentError.value(contractVersion, 'contractVersion');
    }
  }

  final String implementationId;
  final OperationId operationId;
  final ExecutionSite site;
  final int contractVersion;
  final String implementationVersion;
  final Set<String> requiredAssets;
  final Set<String> supportedLocales;
  final Set<String> privacyClasses;
  final bool supportsCancellation;
  final String? coverageProfileId;
  final String? resourceProfileId;
}

/// A changing readiness observation; separate from static capabilities.
class ImplementationAvailability {
  const ImplementationAvailability({
    required this.implementationId,
    required this.generation,
    required this.ready,
    required this.observedAt,
    this.reason,
  });

  final String implementationId;
  final int generation;
  final bool ready;
  final DateTime observedAt;
  final String? reason;
}

/// Mode-filtered logical operations visible to planning and validation.
///
/// The catalog is a snapshot: runtime placement still checks live
/// implementation availability before dispatch.
class OperationCatalog {
  OperationCatalog({
    required this.turnId,
    required this.revision,
    required this.mode,
    required this.policyVersion,
    required this.version,
    required List<OperationSpec> operations,
  }) : operations = List.unmodifiable(operations) {
    if (turnId.isEmpty ||
        policyVersion.isEmpty ||
        revision < 1 ||
        version < 1) {
      throw ArgumentError('Catalog identity and versions must be valid.');
    }
    final ids = this.operations.map((operation) => operation.id).toSet();
    if (ids.length != this.operations.length) {
      throw ArgumentError('Operation catalog entries must have unique IDs.');
    }
  }

  final String turnId;
  final int revision;
  final ExecutionMode mode;
  final String policyVersion;
  final int version;
  final List<OperationSpec> operations;

  OperationSpec? operation(OperationId id) {
    for (final operation in operations) {
      if (operation.id == id) return operation;
    }
    return null;
  }
}
