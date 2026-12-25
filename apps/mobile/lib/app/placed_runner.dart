import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'placed_turn.dart';

/// [registration] with its runner watched by [turn].
AgentRegistration placedRegistration(
  AgentRegistration registration,
  PlacedTurn turn,
) => AgentRegistration(
  specs: registration.specs,
  descriptors: registration.descriptors,
  estimate: registration.estimate,
  runner: _PlacedRunner(registration.runner, turn),
  codecs: registration.codecs,
  renderers: registration.renderers,
  payloadViews: registration.payloadViews,
  roster: registration.roster,
  keywordOperations: registration.keywordOperations,
);

/// Records each attempt, and has a task the phone could not do tried once in
/// the cloud. When the cloud does not do it, the phone's first result is given
/// back without doing the work again.
class _PlacedRunner implements TaskRunner {
  const _PlacedRunner(this.inner, this.turn);

  final TaskRunner inner;
  final PlacedTurn turn;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final onPhone = request.correlation.site == ExecutionSite.local;
    if (onPhone) {
      final kept = turn.keptResult(request.correlation);
      if (kept != null) return _givenTo(request, kept);
    }
    final timer = Stopwatch()..start();
    TaskOutcome? ran;
    final TaskOutcome outcome;
    try {
      outcome = ran = await inner.run(request);
    } finally {
      turn.attempted(request.correlation, timer.elapsed, ran);
    }
    if (!onPhone || !await turn.runsAgain(request, outcome)) return outcome;
    // A failure the executor retries, so that placement is asked again.
    return TaskOutcome(
      correlation: request.correlation,
      status: TaskResultStatus.failed,
      reads: request.reads,
      failure: const TaskFailure(
        code: TaskFailureCode.unavailable,
        retryable: true,
        safeDetail: 'Trying the cloud.',
      ),
      producedAt: outcome.producedAt,
      implementationVersion: outcome.implementationVersion,
    );
  }

  /// [kept] as the answer to a later attempt.
  static TaskOutcome _givenTo(TaskInvocation request, TaskOutcome kept) =>
      TaskOutcome(
        correlation: request.correlation,
        status: kept.status,
        payload: kept.payload,
        findings: kept.findings,
        reads: kept.reads,
        evidence: kept.evidence,
        gaps: kept.gaps,
        failure: kept.failure,
        outputDigest: kept.outputDigest,
        producedAt: kept.producedAt,
        implementationVersion: kept.implementationVersion,
      );
}
