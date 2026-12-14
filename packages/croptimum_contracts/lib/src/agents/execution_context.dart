import '../execution/cancellation.dart';
import '../execution/clock.dart';
import '../execution/deadline.dart';

/// Process-local limits for one execution; never sent as JSON.
final class ExecutionContext {
  const ExecutionContext({
    required this.deadline,
    required this.cancellation,
    required this.clock,
  });

  final Deadline deadline;
  final CancellationToken cancellation;
  final Clock clock;
}
