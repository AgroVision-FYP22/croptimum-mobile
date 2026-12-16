import '../common/equality.dart';
import '../common/ids.dart';
import '../common/instant.dart';
import '../evidence/evidence_reference.dart';
import 'correlation.dart';
import 'gap.dart';
import 'ref.dart';
import 'task_error.dart';
import 'values/typed_value.dart';

/// What came back from one attempt: [TaskOk], [TaskPartial], [TaskFailed] or
/// [TaskCancelled].
///
/// Every constructor throws [FormatException] for an empty implementation
/// version, too many items, repeated keys or IDs, or a gap for another task.
sealed class TaskResult {
  TaskResult._({
    required this.correlation,
    required List<Ref> reads,
    required this.producedAt,
    required this.implementationVersion,
  }) : reads = List.unmodifiable(reads) {
    if (implementationVersion.isEmpty) {
      throw const FormatException('implementationVersion must not be empty');
    }
    if (reads.length > maxItems) throw const FormatException('too many refs');
    if (reads.map((ref) => ref.key).toSet().length != reads.length) {
      throw const FormatException('two refs share a key');
    }
  }

  static const int maxItems = 32;

  /// Higher, because one task can gather several sources.
  static const int maxEvidence = 64;

  /// Echoed unchanged from the request.
  final Correlation correlation;

  /// Echoed from the request.
  final List<Ref> reads;
  final Instant producedAt;
  final String implementationVersion;

  List<EvidenceReference> get evidence => const [];
  List<Gap> get gaps => const [];

  /// Null unless the result carries data.
  TypedValue? get payload => null;

  /// Null unless the attempt failed.
  TaskError? get error => null;

  static List<EvidenceReference> _checkedEvidence(
    List<EvidenceReference> items,
  ) {
    if (items.length > maxEvidence) {
      throw const FormatException('too much evidence');
    }
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw const FormatException('two evidence items share an ID');
    }
    return List.unmodifiable(items);
  }

  static List<Gap> _checkedGaps(List<Gap> items, TaskId task) {
    if (items.length > maxItems) throw const FormatException('too many gaps');
    if (items.any((gap) => gap.taskId != task)) {
      throw const FormatException('gap belongs to another task');
    }
    return List.unmodifiable(items);
  }

  @override
  bool operator ==(Object other) =>
      other is TaskResult &&
      other.runtimeType == runtimeType &&
      other.correlation == correlation &&
      sameList(other.reads, reads) &&
      other.producedAt == producedAt &&
      other.implementationVersion == implementationVersion &&
      other.payload == payload &&
      other.error == error &&
      sameList(other.evidence, evidence) &&
      sameList(other.gaps, gaps);

  @override
  int get hashCode =>
      Object.hash(runtimeType, correlation, producedAt, payload, error);

  @override
  String toString() => '$runtimeType($correlation)';
}

/// The whole answer.
final class TaskOk extends TaskResult {
  TaskOk({
    required super.correlation,
    required super.reads,
    required super.producedAt,
    required super.implementationVersion,
    required this.payload,
    required List<EvidenceReference> evidence,
  }) : evidence = TaskResult._checkedEvidence(evidence),
       super._();

  @override
  final TypedValue payload;

  @override
  final List<EvidenceReference> evidence;
}

/// Some of the answer, with at least one gap saying what is missing.
final class TaskPartial extends TaskResult {
  TaskPartial({
    required super.correlation,
    required super.reads,
    required super.producedAt,
    required super.implementationVersion,
    required this.payload,
    required List<EvidenceReference> evidence,
    required List<Gap> gaps,
  }) : evidence = TaskResult._checkedEvidence(evidence),
       gaps = TaskResult._checkedGaps(gaps, correlation.taskId),
       super._() {
    if (gaps.isEmpty) {
      throw const FormatException('a partial result must name what is missing');
    }
  }

  @override
  final TypedValue payload;

  @override
  final List<EvidenceReference> evidence;

  @override
  final List<Gap> gaps;
}

/// No answer, and why.
final class TaskFailed extends TaskResult {
  TaskFailed({
    required super.correlation,
    required super.reads,
    required super.producedAt,
    required super.implementationVersion,
    required this.error,
    List<Gap> gaps = const [],
  }) : gaps = TaskResult._checkedGaps(gaps, correlation.taskId),
       super._() {
    if (error.code == ErrorCode.cancelled) {
      throw const FormatException('use TaskCancelled for a cancellation');
    }
  }

  @override
  final TaskError error;

  @override
  final List<Gap> gaps;
}

/// The attempt was stopped on purpose.
final class TaskCancelled extends TaskResult {
  TaskCancelled({
    required super.correlation,
    required super.reads,
    required super.producedAt,
    required super.implementationVersion,
  }) : super._();
}
