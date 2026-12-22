part of 'planner.dart';

/// Asks the model only what the farmer's message is about. Code derives the
/// operations, their inputs, their dependencies and any missing input.
class TopicSlmPlanner implements Planner {
  TopicSlmPlanner({
    required this.inference,
    required List<PlannerTopic> topics,
    this.onMetrics,
  }) : topics = List.unmodifiable(topics) {
    final names = {for (final topic in topics) topic.name};
    if (topics.isEmpty || names.length != topics.length) {
      throw ArgumentError('Planner topics must be present and unique.');
    }
  }

  final SlmInference inference;
  final List<PlannerTopic> topics;
  final void Function(SlmMetrics metrics)? onMetrics;

  /// The same for every turn, so the whole prompt before the farmer's message
  /// can be cached.
  late final String _instructions = [
    "Choose the topics of a farmer's message.",
    for (final topic in topics) '- ${topic.name}: ${topic.description}',
    'Reply with one topic name.',
  ].join('\n');

  late final List<SlmExample> _examples = [
    for (final topic in topics)
      for (final message in topic.examples)
        SlmExample(input: jsonEncode(message), output: topic.name),
  ];

  late final String _grammar =
      'root ::= ${topics.map((topic) => jsonEncode(topic.name)).join(' | ')}';

  @override
  Future<PlannerProposal> propose(PlanningRequest request) async {
    final output = await _inferOnce(
      inference,
      request,
      (timeout, cancellation) => SlmRequest(
        role: SlmRole.planner,
        instructions: _instructions,
        fixedInstructionPrefix: _instructions,
        examples: _examples,
        input: jsonEncode(request.question),
        maxOutputTokens: topicPlannerMaxOutputTokens,
        outputGrammar: _grammar,
        timeout: timeout,
        cancellation: cancellation,
      ),
      onMetrics,
    );
    final chosen = topics.where((topic) => topic.name == output.trim());
    if (chosen.isEmpty) {
      throw const PlannerException(PlannerFailureCode.invalidResponse);
    }
    final proposal = proposeOperations(
      catalog: request.catalog,
      inputs: request.inputs,
      wanted: _operations(chosen.single, request),
    );
    if (proposal == null) {
      throw const PlannerException(PlannerFailureCode.unsupportedRequest);
    }
    return proposal;
  }

  Set<OperationId> _operations(PlannerTopic chosen, PlanningRequest request) {
    // The model is accurate for one topic but adds wrong ones when it may name
    // two. A second topic therefore needs explicit words in its own question.
    final served = {if (chosen.operations.isNotEmpty) chosen};
    final parts = splitQuestions(request.question);
    if (served.isNotEmpty && parts.length > 1) {
      for (final part in parts) {
        final text = part.toLowerCase();
        final named = topics
            .where((topic) => topic.keywords.any(text.contains))
            .toList(growable: false);
        if (named.length == 1) served.add(named.single);
      }
    }
    return {
      for (final topic in served) ?_operationFor(topic, request.question),
    };
  }
}

/// The operation inside [topic] that the words of the [question] select.
OperationId? _operationFor(PlannerTopic topic, String question) => topic
    .operations
    .where((operation) => operation.matches(question))
    .firstOrNull
    ?.id;

const _questionStart =
    '(?=(?:what|which|how|when|where|will|is|are|can|does|do|should|tell|give)'
    r'\b)';

final _separator = RegExp(
  // "…, and also …" or "… . And …"
  r'(?:[.?!]\s+|,\s*)(?:and\s+|also\b,?\s*)+(?=\w)'
  // "… and will it …"
  '|[,.?!]?\\s+and\\s+$_questionStart'
  // "…? How …"
  '|\\?\\s+$_questionStart',
  caseSensitive: false,
);

/// The separate questions in an English message. Fragments of one or two words
/// are not questions of their own.
List<String> splitQuestions(String message) => [
  for (final part in message.split(_separator))
    if (part.trim().split(RegExp(r'\s+')).length >= 3) part.trim(),
];
