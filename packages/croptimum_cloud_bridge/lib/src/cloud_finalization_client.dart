import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'access_token_source.dart';
import 'base_address.dart';
import 'cloud_sender.dart';
import 'finalization_board.dart';
import 'finalization_reply.dart';
import 'http_transport.dart';
import 'task_failure.dart';

/// Has the answer of a phone-owned turn written and judged in the cloud,
/// through `POST /edge/finalizations`.
///
/// The phone keeps the turn: this sends what its tasks found and returns the
/// decision. [CloudSender] says how it is sent.
class CloudFinalizationClient {
  /// [codecs] supply the wire form of task inputs and result payloads.
  /// [onConsentRequired] is told when the server refuses until the farmer
  /// consents to AI processing.
  ///
  /// Throws [ArgumentError] unless [baseAddress] is safe, as
  /// [parseBackendAddress] defines it.
  CloudFinalizationClient({
    required HttpSend transport,
    required Uri baseAddress,
    required AccessTokenSource tokens,
    required Iterable<ValueCodec> codecs,
    void Function()? onConsentRequired,
    DateTime Function()? clock,
  }) : _endpoint = backendEndpoint(baseAddress, const [
         'edge',
         'finalizations',
       ]),
       _codecs = {for (final codec in codecs) codec.type.value: codec},
       _sender = CloudSender(
         transport: transport,
         tokens: tokens,
         onConsentRequired: onConsentRequired,
         clock: clock,
       );

  final Uri _endpoint;
  final Map<String, ValueCodec> _codecs;
  final CloudSender _sender;

  /// Sends the tasks of [snapshot]. [requestId] is new for each revision of a
  /// turn; [revisionsLeft] is how many more the phone will run.
  ///
  /// Returns a pass, revise or abstain decision. Anything else, an error reply
  /// included, is thrown as a [CloudFailure].
  Future<FinalizationReply> finalize({
    required WorkflowSnapshot snapshot,
    required ValidatedPlan plan,
    required Map<String, TypedValue> turnInputs,
    required String question,
    required String locale,
    required String requestId,
    required int revisionsLeft,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final reply = await _send(
      snapshot: snapshot,
      plan: plan,
      turnInputs: turnInputs,
      question: question,
      locale: locale,
      requestId: requestId,
      revisionsLeft: revisionsLeft,
      deadline: deadline,
      cancellation: cancellation,
      read: (body) => readFinalizationReply(
        body,
        turnId: snapshot.turnId,
        revision: snapshot.revision,
        requestId: requestId,
        taskIds: {for (final task in plan.tasks) task.id},
        revisionsLeft: revisionsLeft,
      ),
      codeOf: (reply) => reply.error,
    );
    return reply.decision ??
        (throw CloudFailure(
          reply.error!,
          'The cloud could not write the answer.',
        ));
  }

  /// Asks for one draft that nobody has judged, for development. It is refused
  /// unless the server is set to allow it. Throws like [finalize].
  Future<UnjudgedDraft> writeDraft({
    required WorkflowSnapshot snapshot,
    required ValidatedPlan plan,
    required Map<String, TypedValue> turnInputs,
    required String question,
    required String locale,
    required String requestId,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final reply = await _send(
      snapshot: snapshot,
      plan: plan,
      turnInputs: turnInputs,
      question: question,
      locale: locale,
      requestId: requestId,
      deadline: deadline,
      cancellation: cancellation,
      stage: const {'stage': 'write'},
      read: (body) => readDraftReply(
        body,
        turnId: snapshot.turnId,
        revision: snapshot.revision,
        requestId: requestId,
      ),
      codeOf: (reply) => reply.failure?.code,
    );
    return reply.answer ?? (throw reply.failure!);
  }

  /// Asks for one ruling on [draft], whoever wrote it, for development. It is
  /// refused unless the server is set to allow it. Throws like [finalize].
  Future<CloudRuling> judgeDraft(
    String draft, {
    required WorkflowSnapshot snapshot,
    required ValidatedPlan plan,
    required Map<String, TypedValue> turnInputs,
    required String question,
    required String locale,
    required String requestId,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final reply = await _send(
      snapshot: snapshot,
      plan: plan,
      turnInputs: turnInputs,
      question: question,
      locale: locale,
      requestId: requestId,
      deadline: deadline,
      cancellation: cancellation,
      stage: {'stage': 'judge', 'draft': draft},
      read: (body) => readRulingReply(
        body,
        turnId: snapshot.turnId,
        revision: snapshot.revision,
        requestId: requestId,
      ),
      codeOf: (reply) => reply.failure?.code,
    );
    return reply.answer ?? (throw reply.failure!);
  }

  Future<T> _send<T>({
    required WorkflowSnapshot snapshot,
    required ValidatedPlan plan,
    required Map<String, TypedValue> turnInputs,
    required String question,
    required String locale,
    required String requestId,
    required DateTime deadline,
    required Future<void> cancellation,
    required T Function(List<int> body) read,
    required TaskFailureCode? Function(T reply) codeOf,
    int revisionsLeft = 0,
    Map<String, Object?> stage = const {},
  }) => _sender.send(
    endpoint: _endpoint,
    deadline: deadline,
    cancellation: cancellation,
    prepare: () async {
      final tasks = boardTasks(
        snapshot: snapshot,
        plan: plan,
        turnInputs: turnInputs,
        codecs: _codecs,
      );
      return (deadlineAt) => (
        contentType: 'application/json',
        bytes: utf8.encode(
          jsonEncode({
            'v': 1,
            'turnId': snapshot.turnId,
            'revision': snapshot.revision,
            'requestId': requestId,
            'question': question,
            'locale': locale,
            'deadlineAt': _wireTime(deadlineAt),
            'revisionsLeft': revisionsLeft,
            'tasks': tasks,
            ...stage,
          }),
        ),
      );
    },
    read: read,
    codeOf: codeOf,
  );

  /// UTC with milliseconds, the only form the server accepts.
  static String _wireTime(DateTime value) =>
      DateTime.fromMillisecondsSinceEpoch(
        value.millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();
}
