import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'draft.dart';

/// One line of the answer, before it is worded. The Synthesizer turns it into
/// text and a claim together, so the two cannot drift apart.
class Fragment {
  Fragment({
    required this.key,
    required this.kind,
    required this.taskId,
    this.args = const {},
    this.citations = const [],
    this.values = const [],
    this.optional = false,
  });

  /// The message key in the language catalogs.
  final String key;
  final ClaimKind kind;
  final String taskId;
  final Map<String, String> args;
  final List<Citation> citations;
  final List<BoundValue> values;

  /// Dropped first when the answer is too long.
  final bool optional;
}

class RenderContext {
  const RenderContext({
    required this.now,
    required this.policy,
    this.holdDoses = false,
  });

  /// The time the answer is written, for freshness.
  final DateTime now;
  final FreshnessPolicy policy;

  /// Whether the amounts of a cloud result wait until its cause is settled.
  final bool holdDoses;
}

/// Turns one kind of task result into fragments.
///
/// Each agent adds a renderer for its own result type. A result with no
/// renderer is reported as a gap, never as invented text.
abstract interface class FindingRenderer {
  /// The payload type this renderer handles.
  ValueType get type;

  /// The operations that produce it, used to word an "unavailable" line.
  Set<OperationId> get operationIds;

  /// The message used when the task produced no accepted result.
  String get unavailableKey;

  List<Fragment> render(TaskOutcome result, RenderContext context);
}
