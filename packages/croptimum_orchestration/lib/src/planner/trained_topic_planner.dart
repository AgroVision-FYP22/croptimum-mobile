part of 'planner.dart';

/// Asks for zero, one or two topics in the exact format the Planner's LoRA
/// adapter was trained on. Code builds the plan, as in [TopicSlmPlanner].
///
/// Use it only with that adapter: the bare model answers this prompt badly.
/// The prompt, grammar and parsing copy the adapter's training code character
/// for character. Changing any of them means training again.
class TrainedTopicSlmPlanner implements Planner {
  TrainedTopicSlmPlanner({
    required this.inference,
    required List<PlannerTopic> topics,
    this.onUnserved,
    this.onMetrics,
  }) : topics = List.unmodifiable(topics) {
    final names = {for (final topic in topics) topic.name};
    if (topics.isEmpty ||
        names.length != topics.length ||
        names.contains(_none)) {
      throw ArgumentError('Planner topics must be present and unique.');
    }
  }

  static const _none = 'none';
  static const _and = ' and ';

  final SlmInference inference;
  final List<PlannerTopic> topics;

  /// Receives the topics the model named that the plan does not cover, when
  /// there are any. It is called before [propose] returns or declines.
  final void Function(List<PlannerTopic> topics)? onUnserved;
  final void Function(SlmMetrics metrics)? onMetrics;

  late final String _instructions = [
    "Pick the topics a farmer's message asks about, using only this list:",
    for (final topic in topics) '- ${topic.name}: ${topic.description}',
    'Reply with the topic name. If the message has separate questions about '
        'two topics, reply with both names joined by "and". If no topic in '
        'the list fits, reply none. Reply with nothing else.',
  ].join('\n');

  late final String _grammar = [
    'root ::= ${jsonEncode(_none)}',
    for (final topic in topics) _alternative(topic),
  ].join(' | ');

  String _alternative(PlannerTopic first) {
    final second = [
      for (final topic in topics)
        if (topic != first) jsonEncode('$_and${topic.name}'),
    ];
    final name = jsonEncode(first.name);
    return second.isEmpty ? name : '$name (${second.join(' | ')})?';
  }

  /// Throws [PlannerFailureCode.unsupportedRequest] when the model validly
  /// answers `none`, or names only topics without an available operation.
  @override
  Future<PlannerProposal> propose(PlanningRequest request) async {
    final output = await _inferOnce(
      inference,
      request,
      (timeout, cancellation) => SlmRequest(
        role: SlmRole.planner,
        instructions: _instructions,
        fixedInstructionPrefix: _instructions,
        input: 'MESSAGE:\n${_collapse(request.question)}\nTopics:',
        maxOutputTokens: trainedTopicPlannerMaxOutputTokens,
        outputGrammar: _grammar,
        timeout: timeout,
        cancellation: cancellation,
      ),
      onMetrics,
    );
    final chosen = {
      for (final topic in _parse(output))
        topic: _operationFor(topic, request.question),
    };
    final proposal = proposeOperations(
      catalog: request.catalog,
      inputs: request.inputs,
      wanted: {for (final operation in chosen.values) ?operation},
    );
    final planned = {
      for (final task in proposal?.tasks ?? const <ProposedTask>[])
        task.operationId,
    };
    final unserved = [
      for (final MapEntry(key: topic, value: operation) in chosen.entries)
        if (!planned.contains(operation)) topic,
    ];
    if (unserved.isNotEmpty) onUnserved?.call(unserved);
    if (proposal == null) {
      throw const PlannerException(PlannerFailureCode.unsupportedRequest);
    }
    return proposal;
  }

  List<PlannerTopic> _parse(String output) {
    final text = output.trim();
    if (text == _none) return const [];
    final names = text.split(_and);
    final chosen = [
      for (final name in names)
        ?topics.where((topic) => topic.name == name).firstOrNull,
    ];
    if (names.length > 2 ||
        chosen.length != names.length ||
        chosen.toSet().length != chosen.length) {
      throw const PlannerException(PlannerFailureCode.invalidResponse);
    }
    return chosen;
  }

  /// The characters Python's `str.split()` treats as white space, which the
  /// training code used. Dart's `\s` is a slightly different set.
  static final _whitespace = RegExp(
    r'[\t-\r\x1c-\x20\x85\xa0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+',
  );

  static String _collapse(String message) =>
      message.split(_whitespace).where((word) => word.isNotEmpty).join(' ');
}
