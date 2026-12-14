import '../execution/execution_site.dart';
import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// Identifies one attempt at one task, echoed by its result.
final class Correlation {
  Correlation({
    required this.turnId,
    required this.revision,
    required this.taskId,
    required this.attempt,
    required this.requestId,
    required this.op,
    required this.site,
    required this.implId,
  }) {
    checkString(turnId, 'turnId');
    checkAtLeast(revision, 1, 'revision');
    checkString(taskId, 'taskId', pattern: taskIdPattern);
    checkAtLeast(attempt, 1, 'attempt');
    checkString(requestId, 'requestId');
    checkString(op, 'op', pattern: operationPattern);
    checkString(implId, 'implId');
  }

  /// Decodes a correlation found at [path].
  static Correlation fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    r.requireInt('v', min: version, max: version);
    final value = Correlation(
      turnId: r.requireString('turnId'),
      revision: r.requireInt('revision', min: 1),
      taskId: r.requireString('taskId', pattern: taskIdPattern),
      attempt: r.requireInt('attempt', min: 1),
      requestId: r.requireString('requestId'),
      op: r.requireString('op', pattern: operationPattern),
      site: r.requireEnum('site', ExecutionSite.fromWire),
      implId: r.requireString('implId'),
    );
    r.done();
    return value;
  }

  /// The only supported contract version, sent as `v`.
  static const int version = 1;

  final String turnId;
  final int revision;
  final String taskId;
  final int attempt;
  final String requestId;

  /// `agent.operation`.
  final String op;
  final ExecutionSite site;
  final String implId;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'v': version,
    'turnId': turnId,
    'revision': revision,
    'taskId': taskId,
    'attempt': attempt,
    'requestId': requestId,
    'op': op,
    'site': site.wireName,
    'implId': implId,
  };
}
