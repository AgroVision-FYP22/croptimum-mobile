import '../execution/cancellation.dart';
import '../execution/clock.dart';
import '../execution/deadline.dart';

/// Process-local limits for one execution; never sent as JSON.
final class ExecutionContext {
  /// Bundles the limits for one execution.
  const ExecutionContext({
    required this.deadline,
    required this.cancellation,
    required this.clock,
  });

  /// Time left to finish.
  final Deadline deadline;

  /// Signals that the work should stop.
  final CancellationToken cancellation;

  /// Time source for timestamps and durations.
  final Clock clock;
}
