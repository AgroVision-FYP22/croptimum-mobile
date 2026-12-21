import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'role_kv_policy.dart';

/// One policy decision or outcome. Contains identifiers, counts and timings
/// only: never prompts, findings, model output or model state.
final class KvEvent {
  KvEvent({
    required this.kind,
    required this.at,
    required this.mode,
    this.runId,
    this.role,
    this.path,
    this.reason,
    Map<String, Object?> fields = const {},
  }) : fields = Map.unmodifiable(fields);

  /// dispatch, outcome, retention, pressure, infeasible, capability.
  final String kind;
  final Duration at;
  final String mode;
  final String? runId;
  final SlmRole? role;
  final KvExecutionPath? path;
  final String? reason;
  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'atUs': at.inMicroseconds,
    'mode': mode,
    if (runId != null) 'runId': runId,
    if (role != null) 'role': role!.name,
    if (path != null) 'path': path!.name,
    if (reason != null) 'reason': reason,
    ...fields,
  };

  String toJsonLine() => jsonEncode(toJson());
}

abstract interface class KvEventSink {
  void add(KvEvent event);
}

final class MemoryKvEventSink implements KvEventSink {
  final events = <KvEvent>[];

  @override
  void add(KvEvent event) => events.add(event);

  /// JSON Lines for the research runner.
  String toJsonLines() => events.map((e) => e.toJsonLine()).join('\n');
}
