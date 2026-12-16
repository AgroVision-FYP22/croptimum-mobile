import '../common/equality.dart';
import '../common/instant.dart';
import '../common/language.dart';
import 'correlation.dart';
import 'ref.dart';
import 'values/typed_value.dart';

/// What a worker is asked to do.
final class TaskRequest {
  /// Throws [FormatException] for a malformed port name, too many inputs or
  /// refs, or two refs with one key.
  TaskRequest({
    required this.correlation,
    required Map<String, TypedValue> inputs,
    required List<Ref> reads,
    required this.deadlineAt,
    required this.language,
  }) : inputs = Map.unmodifiable(inputs),
       reads = List.unmodifiable(reads) {
    if (inputs.length > maxItems || reads.length > maxItems) {
      throw const FormatException('too many inputs or refs');
    }
    if (!inputs.keys.every(_port.hasMatch)) {
      throw const FormatException('malformed port name');
    }
    if (reads.map((ref) => ref.key).toSet().length != reads.length) {
      throw const FormatException('two refs share a key');
    }
  }

  static const int maxItems = 32;
  static final _port = RegExp(r'^[a-z][a-zA-Z0-9]{0,31}$');

  final Correlation correlation;

  /// Port name to value. A worker gets only what its operation declares.
  final Map<String, TypedValue> inputs;

  /// The stored versions the inputs came from.
  final List<Ref> reads;

  /// A fixed moment, not a length of time.
  final Instant deadlineAt;
  final Language language;

  bool isExpired(Instant now) => !now.isBefore(deadlineAt);

  /// A retry of the same invocation. The deadline does not move.
  ///
  /// Throws [ArgumentError] unless [next] is a later attempt of the same
  /// invocation and operation.
  TaskRequest nextAttempt(Correlation next) {
    if (next.invocationId != correlation.invocationId ||
        next.taskId != correlation.taskId ||
        next.turnId != correlation.turnId ||
        next.revision != correlation.revision ||
        next.op != correlation.op ||
        next.attempt <= correlation.attempt) {
      throw ArgumentError.value(next, 'next', 'is not a later attempt');
    }
    return TaskRequest(
      correlation: next,
      inputs: inputs,
      reads: reads,
      deadlineAt: deadlineAt,
      language: language,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TaskRequest &&
      other.correlation == correlation &&
      sameMap(other.inputs, inputs) &&
      sameList(other.reads, reads) &&
      other.deadlineAt == deadlineAt &&
      other.language == language;

  @override
  int get hashCode =>
      Object.hash(correlation, inputs.length, deadlineAt, language);
}
