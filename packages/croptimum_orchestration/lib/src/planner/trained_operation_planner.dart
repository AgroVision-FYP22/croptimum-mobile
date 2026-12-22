part of 'planner.dart';

const _none = 'none';
const _and = ' and ';

/// The part of the trained Planner's request that is the same for every
/// message. Build it once, when the app starts.
///
/// Each of [choices] stands for one operation, or for a subject the app has no
/// operation for. The prompt calls them "topics" because the adapter was
/// trained on that word.
///
/// The wording and grammar copy the adapter's training code character for
/// character. Changing them means training again.
class TrainedPlannerPrompt {
  /// Throws [ArgumentError] if [choices] is empty, repeats a name, uses `none`,
  /// or gives a choice more than one operation.
  TrainedPlannerPrompt(List<PlannerTopic> choices)
    : choices = List.unmodifiable(choices),
      instructions = [
        "Pick the topics a farmer's message asks about, using only this list:",
        for (final choice in choices) '- ${choice.name}: ${choice.description}',
        'Reply with the topic name. If the message has separate questions '
            'about two topics, reply with both names joined by "and". If no '
            'topic in the list fits, reply none. Reply with nothing else.',
      ].join('\n'),
      grammar = [
        'root ::= ${jsonEncode(_none)}',
        for (final choice in choices) _alternative(choice, choices),
      ].join(' | ') {
    final names = <String>{_none};
    for (final choice in choices) {
      if (!names.add(choice.name)) {
        throw ArgumentError.value(
          choice.name,
          'choices',
          'a Planner name must be unique and not "$_none"',
        );
      }
      if (choice.operations.length > 1) {
        throw ArgumentError.value(
          choice.name,
          'choices',
          'a Planner choice stands for one operation',
        );
      }
    }
    if (choices.isEmpty) throw ArgumentError('The Planner needs a choice.');
  }

  final List<PlannerTopic> choices;
  final String instructions;
  final String grammar;

  static String _alternative(PlannerTopic first, List<PlannerTopic> choices) {
    final second = [
      for (final choice in choices)
        if (choice != first) jsonEncode('$_and${choice.name}'),
    ];
    final name = jsonEncode(first.name);
    return second.isEmpty ? name : '$name (${second.join(' | ')})?';
  }
}

/// Asks the model for zero, one or two operations, in the exact format the
/// Planner's LoRA adapter was trained on. Code binds their inputs, adds
/// dependencies and asks for what is missing.
///
/// Use it only with that adapter: the bare model answers this prompt badly.
class TrainedOperationSlmPlanner implements Planner {
  TrainedOperationSlmPlanner({
    required this.inference,
    required this.prompt,
    this.onUnserved,
    this.onMetrics,
  });

  final SlmInference inference;
  final TrainedPlannerPrompt prompt;

  /// Receives the choices the model named that the plan does not cover, when
  /// there are any. It is called before [propose] returns or declines.
  final void Function(List<PlannerTopic> choices)? onUnserved;
  final void Function(SlmMetrics metrics)? onMetrics;

  /// Throws [PlannerFailureCode.unsupportedRequest] when the model validly
  /// answers `none`, or names only choices without an available operation.
  @override
  Future<PlannerProposal> propose(PlanningRequest request) async {
    final output = await _inferOnce(
      inference,
      request,
      (timeout, cancellation) => SlmRequest(
        role: SlmRole.planner,
        instructions: prompt.instructions,
        fixedInstructionPrefix: prompt.instructions,
        input: 'MESSAGE:\n${_collapse(request.question)}\nTopics:',
        maxOutputTokens: trainedPlannerMaxOutputTokens,
        outputGrammar: prompt.grammar,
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
        ?prompt.choices.where((choice) => choice.name == name).firstOrNull,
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
