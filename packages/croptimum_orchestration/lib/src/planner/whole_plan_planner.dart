part of 'planner.dart';

const _absent = '-';
const _missing = '?';

/// Which instructions a whole-plan adapter was trained with. The reply format
/// and grammar are the same. An adapter works only with its own style.
enum WholePlanPromptStyle {
  /// Planner v1: the operation list, then one paragraph.
  short,

  /// Rules and worked examples first, then the operation list.
  long,
}

/// The text and grammar of the whole-plan Planner, whose model writes the
/// operations, the input of each port and which result feeds which operation.
///
/// The wording and grammar copy the adapter's training code (format `plan-v1`)
/// character for character. Changing them means training again. The operation
/// list is not part of that: the adapter is trained to read any list.
///
/// Build it once, when the app starts, from every operation the app declares:
/// [instructions] is then the same in every turn and can be cached.
class WholePlanPrompt {
  /// Throws [ArgumentError] if [operations] is empty, repeats an identifier,
  /// or has one the format cannot write.
  WholePlanPrompt(
    Iterable<OperationSpec> operations, {
    this.style = WholePlanPromptStyle.short,
  }) : operations = List.unmodifiable(operations) {
    final names = <String>{_none};
    for (final spec in this.operations) {
      if (!_name.hasMatch(spec.id.value) || !names.add(spec.id.value)) {
        throw ArgumentError.value(
          spec.id.value,
          'operations',
          'must be unique letters, digits, "_" and "."',
        );
      }
      if (spec.inputs.isEmpty) {
        throw ArgumentError.value(spec.id.value, 'operations', 'has no input');
      }
    }
    if (this.operations.isEmpty) {
      throw ArgumentError('The Planner needs an operation.');
    }
  }

  static final _name = RegExp(r'^[A-Za-z0-9_.]+$');

  final List<OperationSpec> operations;
  final WholePlanPromptStyle style;

  late final String instructions = switch (style) {
    WholePlanPromptStyle.short => _short,
    WholePlanPromptStyle.long => '$_longPlanHead$_listing$_longPlanTail',
  };

  String get _listing =>
      [for (final spec in operations) '- ${_signature(spec)}: ${spec.summary}']
          .join('\n');

  String get _short => [
    "Write the plan for a user's message, using only these operations:",
    _listing,
    'Reply with the operations the message needs, separated by "; ". Give '
        'every input in order: a name from INPUTS, @1 for the result of the '
        'first operation in your reply (@2 for the second), - to leave an '
        'optional input empty, or ? for a required input that is missing. If '
        'no operation fits, reply none. Reply with nothing else.',
  ].join('\n');

  static String _signature(OperationSpec spec) {
    final ports = [
      for (final port in spec.inputs)
        '${port.type.value}${port.required ? '' : '?'}',
    ];
    return '${spec.id.value}(${ports.join(', ')}) -> ${spec.outputType.value}';
  }

  /// The part that changes: the filled [inputs] and the [message].
  String input(List<PlanningInput> inputs, String message) {
    final shown = [
      for (final slot in inputs)
        if (slot.present)
          '${slot.name}:${slot.type.value}${_quoted(slot.sourceText)}',
    ];
    return 'INPUTS: ${shown.isEmpty ? _none : shown.join(', ')}\n'
        'MESSAGE:\n${_collapse(message)}\nPLAN:';
  }

  /// A quote or a line break inside the words would break the format.
  static String _quoted(String? words) {
    final text = _collapse((words ?? '').replaceAll('"', ' '));
    return text.isEmpty ? '' : ' "$text"';
  }

  /// Allows only plans that name listed operations, filled [inputs] of the
  /// right type and earlier tasks. It cannot tell whether `@1` has the right
  /// type, so the reply is still checked.
  String grammar(List<PlanningInput> inputs) {
    final produced = {for (final spec in operations) spec.outputType};
    final rules = <String>[];
    for (var task = 1; task <= wholePlanMaxTasks; task++) {
      final names = <String>[];
      for (final (index, spec) in operations.indexed) {
        final ports = [
          for (final port in spec.inputs)
            _alternatives([
              for (final slot in inputs)
                if (slot.present && slot.type == port.type) slot.name,
              if (produced.contains(port.type))
                for (var earlier = 1; earlier < task; earlier++) '@$earlier',
              if (!port.required)
                _absent
              else if (!inputs.any((s) => s.present && s.type == port.type))
                _missing,
            ]),
        ];
        names.add('t${task}o$index');
        rules.add(
          '${names.last} ::= ${jsonEncode('${spec.id.value}(')} '
          '${ports.join(' ${jsonEncode(', ')} ')} ${jsonEncode(')')}',
        );
      }
      rules.add('t$task ::= ${names.join(' | ')}');
    }
    var tail = '';
    for (var task = wholePlanMaxTasks; task > 1; task--) {
      tail = '(${jsonEncode('; ')} t$task${tail.isEmpty ? '' : ' $tail'})?';
    }
    return ['root ::= ${jsonEncode(_none)} | t1 $tail', ...rules].join('\n');
  }

  static String _alternatives(List<String> texts) =>
      '(${texts.map(jsonEncode).join(' | ')})';
}

typedef _PlannedCall = ({OperationSpec spec, List<String> arguments});

/// Asks the model for the whole plan in one call: the operations, their inputs
/// and their dependencies. Code turns the reply into a proposal and drops what
/// this turn cannot run; the Plan Validator still decides whether it runs.
///
/// Use it only with the adapter trained on this format: the bare model answers
/// this prompt badly.
class WholePlanSlmPlanner implements Planner {
  WholePlanSlmPlanner({
    required this.inference,
    required this.prompt,
    this.onUnserved,
    this.onMetrics,
  });

  final SlmInference inference;
  final WholePlanPrompt prompt;

  /// Receives the operations the model chose that the plan does not cover,
  /// when there are any. It is called before [propose] returns or declines.
  final void Function(List<OperationSpec> operations)? onUnserved;
  final void Function(SlmMetrics metrics)? onMetrics;

  /// Throws [PlannerFailureCode.unsupportedRequest] when the model validly
  /// answers `none`, or names only operations this turn cannot run, and
  /// [PlannerFailureCode.invalidResponse] when the reply breaks the format.
  @override
  Future<PlannerProposal> propose(PlanningRequest request) async {
    final output = await _inferOnce(
      inference,
      request,
      (timeout, cancellation) => SlmRequest(
        role: SlmRole.planner,
        instructions: prompt.instructions,
        fixedInstructionPrefix: prompt.instructions,
        input: prompt.input(request.inputs, request.question),
        maxOutputTokens: wholePlanMaxOutputTokens,
        outputGrammar: prompt.grammar(request.inputs),
        timeout: timeout,
        cancellation: cancellation,
      ),
      onMetrics,
    );
    final calls = _parse(output, request.inputs);
    final unserved = <OperationSpec>{};
    final tasks = _tasks(calls, request, unserved);
    if (unserved.isNotEmpty) onUnserved?.call(unserved.toList());
    if (tasks.isEmpty) {
      throw const PlannerException(PlannerFailureCode.unsupportedRequest);
    }
    return PlannerProposal(
      schemaVersion: plannerSchemaVersion,
      action: PlannerAction.dispatch,
      tasks: tasks,
    );
  }

  /// Checks the reply against the prompt. The model's text is untrusted, also
  /// when a backend ignores the grammar.
  List<_PlannedCall> _parse(String output, List<PlanningInput> inputs) {
    final text = output.trim();
    if (text == _none) return const [];
    final calls = <_PlannedCall>[];
    for (final part in text.split('; ')) {
      final match = _call.firstMatch(part);
      final spec = prompt.operations
          .where((spec) => spec.id.value == match?[1])
          .firstOrNull;
      final arguments = match?[2]!.split(', ') ?? const <String>[];
      if (spec == null || arguments.length != spec.inputs.length) _invalid();
      for (final (index, port) in spec.inputs.indexed) {
        if (!_fits(arguments[index], port, inputs, calls)) _invalid();
      }
      calls.add((spec: spec, arguments: arguments));
    }
    if (calls.length > wholePlanMaxTasks) _invalid();
    return calls;
  }

  static final _call = RegExp(r'^([A-Za-z0-9_.]+)\(([^()]*)\)$');
  static final _reference = RegExp(r'^@([1-9])$');

  static Never _invalid() =>
      throw const PlannerException(PlannerFailureCode.invalidResponse);

  static bool _fits(
    String argument,
    InputPortSpec port,
    List<PlanningInput> inputs,
    List<_PlannedCall> earlier,
  ) {
    final filled = inputs.where((s) => s.present && s.type == port.type);
    if (argument == _absent) return !port.required;
    if (argument == _missing) return port.required && filled.isEmpty;
    if (_reference.firstMatch(argument) case final match?) {
      final index = int.parse(match[1]!) - 1;
      return index < earlier.length &&
          earlier[index].spec.outputType == port.type;
    }
    return filled.any((slot) => slot.name == argument);
  }

  /// The tasks this turn can run. An operation the turn does not allow, or
  /// with a required input nothing can fill, is added to [unserved]. So is one
  /// that must have its result; one that could only use it runs without it.
  static List<ProposedTask> _tasks(
    List<_PlannedCall> calls,
    PlanningRequest request,
    Set<OperationSpec> unserved,
  ) {
    final allowed = {for (final spec in request.catalog.operations) spec.id};
    final tasks = <ProposedTask>[];
    final idOfCall = <String?>[];
    final idOfSignature = <String, String>{};
    for (final (:spec, :arguments) in calls) {
      final bindings = <String, InputBinding>{};
      for (final (index, port) in spec.inputs.indexed) {
        final binding = _bind(arguments[index], port, request.inputs, idOfCall);
        if (binding != null) bindings[port.name] = binding;
      }
      if (!allowed.contains(spec.id) || bindings.length < spec.inputs.length) {
        idOfCall.add(null);
        unserved.add(spec);
        continue;
      }
      // The same task twice is one task; later references follow it.
      final signature = [
        spec.id.value,
        for (final binding in bindings.values)
          '${binding.sourceKind.name}:${binding.sourceId}',
      ].join(' ');
      idOfCall.add(
        idOfSignature.putIfAbsent(signature, () {
          final id = 't${tasks.length + 1}';
          tasks.add(
            ProposedTask(id: id, operationId: spec.id, inputs: bindings),
          );
          return id;
        }),
      );
    }
    return tasks;
  }

  /// Null when [port] is required and nothing in this turn can fill it.
  static InputBinding? _bind(
    String argument,
    InputPortSpec port,
    List<PlanningInput> inputs,
    List<String?> idOfCall,
  ) {
    final (InputSourceKind kind, String? source) = switch (_reference
        .firstMatch(argument)) {
      final match? => (
        InputSourceKind.taskOutput,
        idOfCall[int.parse(match[1]!) - 1],
      ),
      _ => (
        InputSourceKind.turnInput,
        switch (argument) {
          _absent => null,
          // An empty slot is bound on purpose: the validator reports it,
          // and the farmer is asked for it.
          _missing =>
            inputs.where((slot) => slot.type == port.type).firstOrNull?.name,
          _ => argument,
        },
      ),
    };
    if (source == null && port.required) return null;
    return InputBinding(
      sourceKind: source == null ? InputSourceKind.absentOptional : kind,
      sourceId: source,
      valueType: port.type,
    );
  }
}
