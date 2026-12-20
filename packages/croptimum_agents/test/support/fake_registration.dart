import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

AgentRoster roster(String name, List<String> keywords) => AgentRoster(
  displayName: name,
  description: '$name description',
  keywords: keywords,
);

Map<String, AgentRoster> rosterFor(String name, List<String> en) => {
  'en': roster(name, en),
  'si': roster('$name-si', ['$name-si-word']),
  'ta': roster('$name-ta', ['$name-ta-word']),
};

OperationSpec specOf(String id, {String output = 'Thing'}) => OperationSpec(
  id: OperationId(id),
  summary: 'Does $id.',
  inputs: const [],
  outputType: ValueType(output),
  contractVersion: 1,
);

ImplementationDescriptor descriptorOf(String id) => ImplementationDescriptor(
  implementationId: '$id.local',
  operationId: OperationId(id),
  site: ExecutionSite.local,
  contractVersion: 1,
  implementationVersion: '1',
);

ImplementationCostEstimate estimateOf(String implementationId, DateTime now) =>
    ImplementationCostEstimate(
      implementationId: implementationId,
      observedAt: now,
      estimatedLatency: const Duration(milliseconds: 100),
      conservativeLatency: const Duration(milliseconds: 300),
      estimatedTransferBytes: 0,
      estimatedPeakMemoryBytes: 1024,
      qualityLoss: 0,
    );

class NoopRunner implements TaskRunner {
  @override
  Future<TaskOutcome> run(TaskInvocation request) =>
      throw UnimplementedError('not used by these tests');
}

/// A valid registration for the given operations, one descriptor each.
AgentRegistration fakeRegistration(
  List<String> operations, {
  String name = 'Fake',
  List<String> keywords = const ['fake'],
  Map<String, AgentRoster>? roster,
  List<ImplementationDescriptor>? descriptors,
  ImplementationCostEstimate Function(String, DateTime)? estimate,
}) => AgentRegistration(
  specs: [for (final op in operations) specOf(op)],
  descriptors: descriptors ?? [for (final op in operations) descriptorOf(op)],
  estimate: estimate ?? estimateOf,
  runner: NoopRunner(),
  roster: roster ?? rosterFor(name, keywords),
);
