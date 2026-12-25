import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'access_token_source.dart';
import 'base_address.dart';
import 'cloud_sender.dart';
import 'http_transport.dart';
import 'plan_reply.dart';
import 'task_failure.dart';

/// Has a phone-owned turn planned in the cloud, through `POST /edge/plans`.
///
/// The phone keeps the turn: the reply only proposes tasks, which the phone's
/// plan validator must accept. The server does not have this route yet; see
/// `docs/contracts/placement-messages.md`. [CloudSender] says how it is sent.
class CloudPlanClient {
  /// [onConsentRequired] is told when the server refuses until the farmer
  /// consents to AI processing.
  ///
  /// Throws [ArgumentError] unless [baseAddress] is safe, as
  /// [parseBackendAddress] defines it.
  CloudPlanClient({
    required HttpSend transport,
    required Uri baseAddress,
    required AccessTokenSource tokens,
    void Function()? onConsentRequired,
    DateTime Function()? clock,
  }) : _endpoint = backendEndpoint(baseAddress, const ['edge', 'plans']),
       _sender = CloudSender(
         transport: _knowsRoute(transport),
         tokens: tokens,
         onConsentRequired: onConsentRequired,
         clock: clock,
       );

  final Uri _endpoint;
  final CloudSender _sender;

  /// Asks for a plan of [question].
  ///
  /// [present] names the inputs the phone has and [askable] those it knows.
  /// Only the names are sent: a photo or a position never is. [crop] is sent
  /// as written, so give it only when the farmer shares it. [today] is the
  /// phone's date, `YYYY-MM-DD`.
  ///
  /// Anything but a plan is thrown as a [CloudFailure].
  Future<CloudPlan> plan({
    required String turnId,
    required int revision,
    required String requestId,
    required String question,
    required String locale,
    required String today,
    required Set<String> present,
    required Set<String> askable,
    required Set<OperationId> operations,
    required DateTime deadline,
    required Future<void> cancellation,
    String? crop,
  }) async {
    final reply = await _sender.send(
      endpoint: _endpoint,
      deadline: deadline,
      cancellation: cancellation,
      prepare: () async =>
          (deadlineAt) => (
            contentType: 'application/json',
            bytes: utf8.encode(
              jsonEncode({
                'v': 1,
                'turnId': turnId,
                'revision': revision,
                'requestId': requestId,
                'deadlineAt': _wireTime(deadlineAt),
                'question': question,
                'locale': locale,
                'today': today,
                'crop': ?crop,
                'inputs': present.toList(),
                'operations': [for (final op in operations) op.value],
              }),
            ),
          ),
      read: (body) => readPlanReply(
        body,
        turnId: turnId,
        revision: revision,
        requestId: requestId,
        operations: operations,
        inputs: askable,
      ),
      codeOf: (reply) => reply.error,
    );
    return reply.plan ??
        (throw CloudFailure(reply.error!, 'The cloud could not plan this.'));
  }

  /// A server without this route is told apart from one that answers badly, so
  /// that the app can stop asking.
  static HttpSend _knowsRoute(HttpSend send) =>
      (
        method,
        uri, {
        required headers,
        required body,
        required timeout,
        cancel,
      }) async {
        final reply = await send(
          method,
          uri,
          headers: headers,
          body: body,
          timeout: timeout,
          cancel: cancel,
        );
        if (reply.statusCode == 404) {
          throw const CloudFailure(
            TaskFailureCode.unsupported,
            'The server does not make plans.',
          );
        }
        return reply;
      };

  /// UTC with milliseconds, the only form the server accepts.
  static String _wireTime(DateTime value) =>
      DateTime.fromMillisecondsSinceEpoch(
        value.millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();
}
