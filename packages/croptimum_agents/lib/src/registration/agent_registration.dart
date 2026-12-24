import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../judge/payload_view.dart';
import '../synthesis/finding_renderer.dart';

/// The languages every roster must cover.
const rosterLanguages = ['en', 'si', 'ta'];

/// How an agent describes itself in one language: for a menu or a prompt, and
/// for the keyword fallback used when the Planner cannot be used.
class AgentRoster {
  AgentRoster({
    required this.displayName,
    required this.description,
    required List<String> keywords,
  }) : keywords = List.unmodifiable(keywords);

  final String displayName;
  final String description;

  /// Words that suggest the agent is needed. Lower case.
  final List<String> keywords;

  bool get isComplete =>
      displayName.trim().isNotEmpty &&
      description.trim().isNotEmpty &&
      keywords.isNotEmpty &&
      keywords.every((word) => word.trim().isNotEmpty);
}

/// Everything one agent contributes, in one place.
///
/// `defaultRegistrations()` is the only list an agent is added to. The Planner's
/// catalog, plan validation, placement, routing, storage, wording and checking
/// all derive from it, so adding an agent cannot leave one of them behind.
class AgentRegistration {
  /// Throws [ArgumentError] if there are no specs, if a descriptor names an
  /// operation that is not in [specs], if a spec has no descriptor (it could
  /// never be placed), if keywords would select an operation that is not in
  /// [specs], or if [roster] misses one of [rosterLanguages].
  AgentRegistration({
    required List<OperationSpec> specs,
    required List<ImplementationDescriptor> descriptors,
    required this.estimate,
    required this.runner,
    List<ValueCodec> codecs = const [],
    List<FindingRenderer> renderers = const [],
    List<PayloadView> payloadViews = const [],
    required Map<String, AgentRoster> roster,
    Set<OperationId>? keywordOperations,
  }) : specs = List.unmodifiable(specs),
       descriptors = List.unmodifiable(descriptors),
       codecs = List.unmodifiable(codecs),
       renderers = List.unmodifiable(renderers),
       payloadViews = List.unmodifiable(payloadViews),
       roster = Map.unmodifiable(roster),
       keywordOperations = Set.unmodifiable(
         keywordOperations ?? {for (final spec in specs) spec.id},
       ) {
    if (specs.isEmpty) {
      throw ArgumentError('A registration needs at least one operation.');
    }
    final operations = {for (final spec in specs) spec.id};
    if (operations.length != specs.length) {
      throw ArgumentError('A registration lists an operation twice.');
    }
    for (final descriptor in descriptors) {
      if (!operations.contains(descriptor.operationId)) {
        throw ArgumentError(
          'Descriptor ${descriptor.implementationId} is for '
          '${descriptor.operationId.value}, which the registration does not '
          'declare.',
        );
      }
    }
    final placed = {for (final d in descriptors) d.operationId};
    for (final operation in operations) {
      if (!placed.contains(operation)) {
        throw ArgumentError(
          'Operation ${operation.value} has no descriptor, so it could never '
          'be placed.',
        );
      }
    }
    for (final operation in this.keywordOperations) {
      if (!operations.contains(operation)) {
        throw ArgumentError(
          'Keywords select ${operation.value}, which the registration does not '
          'declare.',
        );
      }
    }
    for (final language in rosterLanguages) {
      final entry = roster[language];
      if (entry == null || !entry.isComplete) {
        throw ArgumentError(
          'The roster needs a name, a description and keywords in "$language".',
        );
      }
    }
  }

  /// The operations the Planner may use.
  final List<OperationSpec> specs;

  /// The concrete implementations Placement chooses among.
  final List<ImplementationDescriptor> descriptors;

  /// A starting estimate of what running an implementation costs, until
  /// measured values exist. [now] stamps it.
  final ImplementationCostEstimate Function(
    String implementationId,
    DateTime now,
  )
  estimate;

  /// Runs every operation in [specs].
  final TaskRunner runner;

  /// One codec per result value type, for the durable store.
  final List<ValueCodec> codecs;

  /// Wording for each result type.
  final List<FindingRenderer> renderers;

  /// How the Judge reads each result type.
  final List<PayloadView> payloadViews;

  /// Keyed `en`, `si`, `ta`.
  final Map<String, AgentRoster> roster;

  /// The operations the roster's keywords select when the Planner cannot be
  /// used. All of [specs] unless the agent says otherwise.
  final Set<OperationId> keywordOperations;
}
