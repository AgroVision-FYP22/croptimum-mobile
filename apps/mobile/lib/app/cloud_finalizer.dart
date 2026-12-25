import 'dart:math';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'cloud_tasks.dart';
import 'turn_inputs/turn_inputs.dart';

/// How many times the Judge may send tasks back in one turn. The executor is
/// given this number, and the cloud is told how many are left of it.
const judgeRevisions = 2;

/// The longest the phone waits for a cloud-written answer.
const cloudAnswerLimit = Duration(seconds: 45);

/// The least of the turn that stays for the phone to write the answer itself.
const phoneAnswerReserve = Duration(seconds: 30);

const _partlyConfirmed = 'Some parts could not be confirmed.';

/// Has the cloud write and judge the answer of a hybrid turn, and writes it on
/// the phone whenever the cloud cannot or must not.
class CloudFirstFinalizer implements WorkflowFinalizer {
  CloudFirstFinalizer({
    required this.phone,
    required this.client,
    required this.cloud,
    required this.plan,
    required this.inputs,
    required this.question,
    required this.identities,
    this.answerLimit = cloudAnswerLimit,
    this.onLostLink,
    this.onFailure,
  });

  /// The phone's own finalizer.
  final WorkflowFinalizer phone;
  final CloudFinalizationClient client;

  /// Whether the cloud is still usable in this turn.
  final CloudTurn cloud;
  final ValidatedPlan plan;
  final TurnInputs inputs;

  /// What the farmer asked, as written.
  final String question;
  final RequestIdentityGenerator identities;
  final Duration answerLimit;

  /// Asked when the connection was lost: true once the same request may be
  /// sent again. [until] is when the wait for the answer ends. Null never
  /// waits.
  final Future<bool> Function(DateTime until, Future<void> cancellation)?
  onLostLink;

  /// Told why the cloud wrote nothing.
  final void Function(TaskFailureCode code)? onFailure;

  /// Where the answer, or the reason for none, was written. Null until then.
  ExecutionSite? get writtenBy => _writtenBy;
  ExecutionSite? _writtenBy;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    Future<FinalizationProposal> onPhone() async => _written(
      ExecutionSite.local,
      await phone.synthesizeAndJudge(
        snapshot: snapshot,
        gaps: gaps,
        locale: locale,
        deadline: deadline,
        cancellation: cancellation,
      ),
    );

    final spare = deadline.difference(DateTime.now()) - phoneAnswerReserve;
    final wait = spare < answerLimit ? spare : answerLimit;
    final obstacle = cloudObstacle(
      cloud: cloud,
      plan: plan,
      snapshot: snapshot,
      question: question,
    );
    if (wait <= cloudReplyGrace || obstacle != null) return onPhone();

    final requestId = identities.createId();
    final until = DateTime.now().add(wait);
    Future<FinalizationReply> send() => client.finalize(
      snapshot: snapshot,
      plan: plan,
      turnInputs: inputs.values,
      question: question,
      locale: locale,
      requestId: requestId,
      revisionsLeft: max(
        0,
        judgeRevisions - (snapshot.revision - plan.turn.revision),
      ),
      // The client waits a little past the deadline it is given.
      deadline: until.toUtc().subtract(cloudReplyGrace),
      cancellation: cancellation,
    );

    final FinalizationReply reply;
    try {
      FinalizationReply? first;
      try {
        first = await send();
      } on CloudFailure catch (failure) {
        if (failure.code != TaskFailureCode.network ||
            !await (onLostLink?.call(until, cancellation) ??
                Future.value(false))) {
          rethrow;
        }
      }
      reply = first ?? await send();
    } on CloudFailure catch (failure) {
      if (failure.code == TaskFailureCode.cancelled) {
        return FinalizationProposal(
          decision: JudgeDecision.abstain,
          safeReason: 'Turn cancelled.',
        );
      }
      // Results that cannot be written up together say nothing about the
      // cloud's health.
      if (failure.code != TaskFailureCode.incompatible) {
        cloud.fail(failure.code);
      }
      onFailure?.call(failure.code);
      return onPhone();
    }

    switch (reply) {
      case AnswerPassed():
        final text = _withSources(reply);
        if (namesRestrictedPesticide(text)) return onPhone();
        return _written(
          ExecutionSite.cloud,
          FinalizationProposal(decision: JudgeDecision.pass, finalText: text),
        );
      case AnswerAbstain():
        return _written(
          ExecutionSite.cloud,
          FinalizationProposal(
            decision: JudgeDecision.abstain,
            safeReason: reply.safeReason,
          ),
        );
      case AnswerRevise():
        _writtenBy = null;
        return FinalizationProposal(
          decision: JudgeDecision.revise,
          taskIdsToRevise: reply.taskIds,
        );
    }
  }

  FinalizationProposal _written(
    ExecutionSite site,
    FinalizationProposal proposal,
  ) {
    _writtenBy = proposal.decision == JudgeDecision.revise ? null : site;
    return proposal;
  }

  /// The cloud's answer unchanged, then each source it does not name itself.
  static String _withSources(AnswerPassed answer) {
    final notes = [
      ...{
        for (final (:source, :page) in answer.sources)
          if (!_names(answer.text, source, page))
            page == null ? 'Source: $source' : 'Source: $source, p. $page',
      },
      if (answer.partial) _partlyConfirmed,
    ];
    return notes.isEmpty
        ? answer.text
        : '${answer.text}\n\n${notes.join('\n')}';
  }

  static bool _names(String text, String source, int? page) =>
      text.contains(source) &&
      (page == null || RegExp('\\bp\\. ?$page\\b').hasMatch(text));
}

/// Why the cloud must not be asked to write or judge an answer to [question],
/// or null when it may.
String? cloudObstacle({
  required CloudTurn cloud,
  required ValidatedPlan plan,
  required WorkflowSnapshot snapshot,
  required String question,
}) {
  if (cloud.unready case final reason?) return reason;
  if (question.trim().isEmpty) return 'there is no question';
  final accepted = [
    for (final record in snapshot.tasks)
      if (record.state == TaskState.succeeded ||
          record.state == TaskState.partial)
        ?snapshot.acceptedResults[record.taskId],
  ];
  if (accepted.isEmpty) return 'no task has a result';
  // A task that used the location can show it in what it found, such as the
  // source line of a forecast.
  final usedLocation = plan.tasks.any(
    (task) => task.inputs.values.any(
      (binding) =>
          binding.sourceKind != InputSourceKind.absentOptional &&
          binding.valueType == locationValueType,
    ),
  );
  if (usedLocation && !plan.turn.permissions.shareLocation) {
    return 'the results used the location, which is not shared';
  }
  // The server's disease finding has no field for the phone's official
  // products, so it would refuse the whole request.
  final hasProducts = accepted.any(
    (result) =>
        result.correlation.site == ExecutionSite.local &&
        switch (result.payload?.value) {
          final DiseaseFinding finding => finding.treatments != null,
          _ => false,
        },
  );
  return hasProducts
      ? 'the server refuses the products in the phone disease result'
      : null;
}
