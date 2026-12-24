import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../judge/payload_view.dart';
import '../synthesis/finding_renderer.dart';
import 'agent_registration.dart';

/// The operation catalog for one turn, from every registered operation.
///
/// Throws [ArgumentError] if two registrations declare the same operation.
OperationCatalog catalogFrom(
  List<AgentRegistration> registrations, {
  required String turnId,
  required int revision,
  required ExecutionMode mode,
  required String policyVersion,
  int version = 1,
}) => OperationCatalog(
  turnId: turnId,
  revision: revision,
  mode: mode,
  policyVersion: policyVersion,
  version: version,
  operations: [for (final r in registrations) ...r.specs],
);

List<ImplementationDescriptor> descriptorsFrom(
  List<AgentRegistration> registrations,
) => [for (final r in registrations) ...r.descriptors];

/// The starting cost estimate of every implementation, keyed by its ID.
///
/// Throws [StateError] if a registration returns an estimate for the wrong
/// implementation.
Map<String, ImplementationCostEstimate> estimatesFrom(
  List<AgentRegistration> registrations,
  DateTime now,
) {
  final estimates = <String, ImplementationCostEstimate>{};
  for (final registration in registrations) {
    for (final descriptor in registration.descriptors) {
      final estimate = registration.estimate(descriptor.implementationId, now);
      if (estimate.implementationId != descriptor.implementationId) {
        throw StateError(
          'The estimate for ${descriptor.implementationId} names '
          '${estimate.implementationId}.',
        );
      }
      estimates[descriptor.implementationId] = estimate;
    }
  }
  return estimates;
}

List<ValueCodec> codecsFrom(List<AgentRegistration> registrations) => [
  for (final r in registrations) ...r.codecs,
];

List<FindingRenderer> renderersFrom(List<AgentRegistration> registrations) => [
  for (final r in registrations) ...r.renderers,
];

List<PayloadView> payloadViewsFrom(List<AgentRegistration> registrations) => [
  for (final r in registrations) ...r.payloadViews,
];

/// The operations whose agent seems to be asked for, by plain keyword match.
///
/// This is the fallback for when the Planner cannot be used. It is
/// deterministic and uses no language model. A keyword counts, ignoring case, if
/// it appears in [question], in the keywords for [language] or in English, since
/// farmers mix languages. The `keywordOperations` of a matching agent are
/// returned, in registration order; the caller keeps those whose required inputs are present.
List<OperationId> keywordFallback(
  List<AgentRegistration> registrations,
  String question,
  String language,
) {
  final text = question.toLowerCase();
  final operations = <OperationId>[];
  for (final registration in registrations) {
    final words = {
      ...?registration.roster[language]?.keywords,
      ...?registration.roster['en']?.keywords,
    };
    if (words.any((word) => text.contains(word.toLowerCase()))) {
      for (final spec in registration.specs) {
        if (registration.keywordOperations.contains(spec.id) &&
            !operations.contains(spec.id)) {
          operations.add(spec.id);
        }
      }
    }
  }
  return operations;
}
