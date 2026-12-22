part of 'planner.dart';

/// Makes one Planner call within the request's deadline and cancellation, and
/// returns the raw output. Every failure is a [PlannerException].
Future<String> _inferOnce(
  SlmInference inference,
  PlanningRequest request,
  SlmRequest Function(Duration timeout, SlmCancellation cancellation) build,
  void Function(SlmMetrics metrics)? onMetrics,
) async {
  final remaining = request.deadline.difference(DateTime.now());
  if (remaining <= Duration.zero) {
    throw const PlannerException(PlannerFailureCode.deadlineExceeded);
  }
  final cancellation = SlmCancellation();
  unawaited(request.cancellation.then((_) => cancellation.cancel()));
  final result =
      await Future.any<SlmResult>([
        inference.infer(build(remaining, cancellation)),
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
    SlmSuccess(:final output) => output,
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
