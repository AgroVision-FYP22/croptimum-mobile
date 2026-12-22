part of 'planner.dart';

/// Asks the model for zero, one or two operations, in the exact format the
/// Planner's LoRA adapter was trained on. Code binds their inputs, adds
/// dependencies and asks for what is missing.
///
/// Each of [choices] stands for one operation, or for a subject the app has no
/// operation for. The prompt calls them "topics" because the adapter was
/// trained on that word.
///
/// Use it only with that adapter: the bare model answers this prompt badly.
/// The prompt, grammar and parsing copy the adapter's training code character
/// for character. Changing any of them means training again.
class TrainedOperationSlmPlanner implements Planner {
  TrainedOperationSlmPlanner({
    required this.inference,
    required List<PlannerTopic> choices,
    this.onUnserved,
    this.onMetrics,
  }) : choices = List.unmodifiable(choices) {
    final names = {for (final choice in choices) choice.name};
    if (choices.isEmpty ||
        names.length != choices.length ||
        names.contains(_none) ||
        choices.any((choice) => choice.operations.length > 1)) {
      throw ArgumentError(
        'Planner choices must be present and unique, with one operation each.',
      );
    }
  }

  static const _none = 'none';
  static const _and = ' and ';

  final SlmInference inference;
  final List<PlannerTopic> choices;

  /// Receives the choices the model named that the plan does not cover, when
  /// there are any. It is called before [propose] returns or declines.
  final void Function(List<PlannerTopic> choices)? onUnserved;
  final void Function(SlmMetrics metrics)? onMetrics;

  late final String _instructions = [
    "Pick the topics a farmer's message asks about, using only this list:",
    for (final choice in choices) '- ${choice.name}: ${choice.description}',
    'Reply with the topic name. If the message has separate questions about '
        'two topics, reply with both names joined by "and". If no topic in '
        'the list fits, reply none. Reply with nothing else.',
  ].join('\n');

  late final String _grammar = [
    'root ::= ${jsonEncode(_none)}',
    for (final choice in choices) _alternative(choice),
  ].join(' | ');

  String _alternative(PlannerTopic first) {
    final second = [
      for (final choice in choices)
        if (choice != first) jsonEncode('$_and${choice.name}'),
    ];
    final name = jsonEncode(first.name);
    return second.isEmpty ? name : '$name (${second.join(' | ')})?';
  }

  /// Throws [PlannerFailureCode.unsupportedRequest] when the model validly
  /// answers `none`, or names only choices without an available operation.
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
        maxOutputTokens: trainedPlannerMaxOutputTokens,
        outputGrammar: _grammar,
        timeout: timeout,
        cancellation: cancellation,
      ),
      onMetrics,
    );
    final chosen = {
      for (final choice in _parse(output))
        choice: choice.operations.firstOrNull?.id,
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
      for (final MapEntry(key: choice, value: operation) in chosen.entries)
        if (!planned.contains(operation)) choice,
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
        ?choices.where((choice) => choice.name == name).firstOrNull,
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
