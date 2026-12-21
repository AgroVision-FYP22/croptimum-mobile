import 'dart:async';
import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';
import 'output_grammar.dart';
import 'prompts.dart';

abstract interface class Planner {
  Future<PlannerProposal> propose(PlanningRequest request);
}

/// Makes one bounded local inference call and decodes its untrusted proposal.
class LocalSlmPlanner implements Planner {
  /// [onOutput] receives streamed text for diagnostics or presentation.
  /// It does not replace decoding the completed proposal or Plan Validator.
  LocalSlmPlanner({
    required this.inference,
    this.maxOutputTokens = defaultPlannerMaxOutputTokens,
    this.maxResponseBytes = defaultPlannerMaxResponseBytes,
    this.onOutput,
    this.onMetrics,
  }) {
    if (maxOutputTokens < 1 || maxResponseBytes < 1) {
      throw ArgumentError('Planner output limits must be positive.');
    }
  }

  final SlmInference inference;
  final int maxOutputTokens;
  final int maxResponseBytes;
  final void Function(String text)? onOutput;
  final void Function(SlmMetrics metrics)? onMetrics;
  final PlannerPromptBuilder _promptBuilder = const PlannerPromptBuilder();
  final PlannerProposalDecoder _decoder = const PlannerProposalDecoder();

  @override
  Future<PlannerProposal> propose(PlanningRequest request) async {
    final remaining = request.deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw const PlannerException(PlannerFailureCode.deadlineExceeded);
    }
    final prompt = _promptBuilder.build(request);
    final cancellation = SlmCancellation();
    unawaited(request.cancellation.then((_) => cancellation.cancel()));
    final modelRequest = SlmRequest(
      role: SlmRole.planner,
      instructions: prompt.instructions,
      fixedInstructionPrefix: PlannerPromptBuilder.fixedInstructions,
      input: prompt.input,
      maxOutputTokens: maxOutputTokens,
      outputConstraint: 'json',
      outputGrammar: plannerOutputGrammar(request),
      timeout: remaining,
      cancellation: cancellation,
      onOutput: onOutput,
    );
    final result =
        await Future.any<SlmResult>([
          inference.infer(modelRequest),
          request.cancellation.then<SlmResult>(
            (_) => throw const PlannerException(PlannerFailureCode.cancelled),
          ),
        ]).timeout(
          remaining,
          onTimeout: () =>
              throw const PlannerException(PlannerFailureCode.deadlineExceeded),
        );
    onMetrics?.call(result.metrics);
    return switch (result) {
      SlmSuccess(:final output) => _decoder.decode(
        output,
        maxBytes: maxResponseBytes,
      ),
      SlmFailure(reason: SlmFailureReason.cancelled) =>
        throw const PlannerException(PlannerFailureCode.cancelled),
      SlmFailure(reason: SlmFailureReason.timedOut) =>
        throw const PlannerException(PlannerFailureCode.deadlineExceeded),
      SlmFailure(:final reason) => throw PlannerException(
        PlannerFailureCode.inferenceFailed,
        inferenceFailureReason: reason,
      ),
    };
  }
}

enum PlannerFailureCode {
  cancelled,
  deadlineExceeded,
  inferenceFailed,
  invalidResponse,
}

class PlannerException implements Exception {
  const PlannerException(this.code, {this.inferenceFailureReason});

  final PlannerFailureCode code;

  /// Preserves a typed inference failure for diagnostics.
  final SlmFailureReason? inferenceFailureReason;
}

/// Strictly decodes the small Planner wire shape into shared data classes.
class PlannerProposalDecoder {
  const PlannerProposalDecoder();

  PlannerProposal decode(
    String source, {
    int maxBytes = defaultPlannerMaxResponseBytes,
  }) {
    if (utf8.encode(source).length > maxBytes) {
      throw const PlannerException(PlannerFailureCode.invalidResponse);
    }
    try {
      _rejectDuplicateObjectKeys(source);
      final decoded = jsonDecode(source);
      final root = _object(decoded, r'$');
      _requireKeys(root, const {'v', 'action', 'tasks', 'slot'}, r'$');
      final version = root['v'];
      if (version is! int) throw const FormatException('v must be an integer');
      final action = root['action'];
      if (action == 'clarify') {
        _requireKeys(root, const {'v', 'action', 'slot'}, r'$');
        return PlannerProposal(
          schemaVersion: version,
          action: PlannerAction.clarify,
          clarificationSlot: _string(root['slot'], r'$.slot'),
        );
      }
      if (action != 'dispatch') {
        throw const FormatException('Unknown Planner action');
      }
      _requireKeys(root, const {'v', 'action', 'tasks'}, r'$');
      final rawTasks = root['tasks'];
      if (rawTasks is! List) {
        throw const FormatException('tasks must be a list');
      }
      final tasks = <ProposedTask>[];
      for (var i = 0; i < rawTasks.length; i++) {
        final path = '\$.tasks[$i]';
        final rawTask = _object(rawTasks[i], path);
        _requireKeys(rawTask, const {'id', 'op', 'inputs', 'optional'}, path);
        final rawInputs = _object(rawTask['inputs'], '$path.inputs');
        final inputs = <String, InputBinding>{};
        for (final entry in rawInputs.entries) {
          final bindingPath = '$path.inputs.${entry.key}';
          final rawBinding = _object(entry.value, bindingPath);
          final sourceKind = rawBinding['from'];
          final sourceType = _string(rawBinding['type'], '$bindingPath.type');
          switch (sourceKind) {
            case 'turn':
              _requireKeys(rawBinding, const {
                'from',
                'id',
                'type',
              }, bindingPath);
              inputs[entry.key] = InputBinding(
                sourceKind: InputSourceKind.turnInput,
                sourceId: _string(rawBinding['id'], '$bindingPath.id'),
                valueType: ValueType(sourceType),
              );
              break;
            case 'task':
              _requireKeys(rawBinding, const {
                'from',
                'id',
                'type',
              }, bindingPath);
              inputs[entry.key] = InputBinding(
                sourceKind: InputSourceKind.taskOutput,
                sourceId: _string(rawBinding['id'], '$bindingPath.id'),
                valueType: ValueType(sourceType),
              );
              break;
            case 'absent':
              _requireKeys(rawBinding, const {'from', 'type'}, bindingPath);
              inputs[entry.key] = InputBinding(
                sourceKind: InputSourceKind.absentOptional,
                valueType: ValueType(sourceType),
              );
              break;
            default:
              throw FormatException('Unknown binding form at $bindingPath');
          }
        }
        final optional = rawTask['optional'];
        if (optional is! bool) {
          throw FormatException('optional must be boolean at $path');
        }
        tasks.add(
          ProposedTask(
            id: _string(rawTask['id'], '$path.id'),
            operationId: OperationId(_string(rawTask['op'], '$path.op')),
            inputs: inputs,
            optional: optional,
          ),
        );
      }
      return PlannerProposal(
        schemaVersion: version,
        action: PlannerAction.dispatch,
        tasks: tasks,
      );
    } on PlannerException {
      rethrow;
    } on Object {
      throw const PlannerException(PlannerFailureCode.invalidResponse);
    }
  }

  Map<String, Object?> _object(Object? value, String path) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw FormatException('Expected an object at $path');
    }
    return value.cast<String, Object?>();
  }

  String _string(Object? value, String path) {
    if (value is! String || value.isEmpty) {
      throw FormatException('Expected a non-empty string at $path');
    }
    return value;
  }

  void _requireKeys(
    Map<String, Object?> object,
    Set<String> allowed,
    String path,
  ) {
    if (object.keys.any((key) => !allowed.contains(key))) {
      throw FormatException('Unexpected field at $path');
    }
  }

  void _rejectDuplicateObjectKeys(String source) {
    final objectKeys = <Set<String>>[];
    var index = 0;
    while (index < source.length) {
      final char = source[index];
      if (char == '"') {
        final end = _stringEnd(source, index);
        var after = end + 1;
        while (after < source.length &&
            _isWhitespace(source.codeUnitAt(after))) {
          after++;
        }
        if (after < source.length &&
            source[after] == ':' &&
            objectKeys.isNotEmpty) {
          final key = jsonDecode(source.substring(index, end + 1)) as String;
          if (!objectKeys.last.add(key)) {
            throw const FormatException('Duplicate object key');
          }
        }
        index = end + 1;
        continue;
      }
      if (char == '{') objectKeys.add(<String>{});
      if (char == '}' && objectKeys.isNotEmpty) objectKeys.removeLast();
      index++;
    }
  }

  int _stringEnd(String source, int start) {
    var index = start + 1;
    while (index < source.length) {
      if (source[index] == r'\') {
        index += 2;
      } else if (source[index] == '"') {
        return index;
      } else {
        index++;
      }
    }
    throw const FormatException('Unterminated string');
  }

  bool _isWhitespace(int codeUnit) =>
      codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0a ||
      codeUnit == 0x0d;
}
