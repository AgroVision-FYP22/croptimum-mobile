/// What the Judge found wrong.
enum IssueCode { missing, stale, ungrounded, uncertain, policy, format }

/// What could fix it.
enum IssueAction {
  /// Fetch the source again by running its task again.
  refresh,

  /// Run the task again.
  rerun,

  /// Write the answer again from the same findings.
  redraft,

  /// Ask the user for an input.
  ask,

  /// Nothing can.
  stop,
}

enum IssueTargetKind { task, synth, input }

/// What an issue is about: one task's result, the wording of the answer, or an
/// input the user has to give.
class IssueTarget {
  const IssueTarget.task(String taskId)
    : kind = IssueTargetKind.task,
      id = taskId;
  const IssueTarget.synth() : kind = IssueTargetKind.synth, id = null;
  const IssueTarget.input(String key) : kind = IssueTargetKind.input, id = key;

  final IssueTargetKind kind;
  final String? id;

  @override
  bool operator ==(Object other) =>
      other is IssueTarget && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => id == null ? kind.name : '${kind.name}:$id';
}

class Issue {
  Issue({
    required this.ruleId,
    required this.code,
    required this.target,
    required this.action,
    List<String> claimIds = const [],
  }) : claimIds = List.unmodifiable(claimIds) {
    if (!_rule.hasMatch(ruleId)) {
      throw ArgumentError.value(ruleId, 'ruleId', 'must look like GRD-03');
    }
  }

  static final _rule = RegExp(r'^[A-Z]{3}-[0-9]{2}$');

  /// The rule that fired, so a verdict can be explained.
  final String ruleId;
  final IssueCode code;
  final IssueTarget target;
  final IssueAction action;

  /// Claims involved, for logs and tests.
  final List<String> claimIds;

  @override
  String toString() => 'Issue($ruleId, $target, ${action.name})';
}
