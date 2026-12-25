import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'access_token_source.dart';
import 'base_address.dart';
import 'cloud_sender.dart';
import 'http_transport.dart';
import 'task_body.dart';
import 'task_failure.dart';
import 'task_reply.dart';

export 'cloud_sender.dart' show cloudReplyGrace;
export 'task_body.dart' show PhotoLoader;

/// Runs one task in the cloud through `POST /edge/tasks`.
///
/// The phone keeps the turn: this only sends the task and turns the reply into
/// a [TaskOutcome]. Every expected problem is a failed or cancelled outcome.
/// [CloudSender] says how it is sent.
class CloudTaskRunner implements TaskRunner {
  /// [codecs] supply the wire form of structured inputs and read result
  /// payloads. [implementationVersion] is the version the phone registered for
  /// this implementation; the executor rejects any other. Without [photos],
  /// tasks that need a photo fail. [onConsentRequired] is told when the server
  /// refuses a task until the farmer consents to AI processing.
  ///
  /// Throws [ArgumentError] unless [baseAddress] is safe, as
  /// [parseBackendAddress] defines it.
  CloudTaskRunner({
    required HttpSend transport,
    required Uri baseAddress,
    required AccessTokenSource tokens,
    required Iterable<ValueCodec> codecs,
    required this.implementationVersion,
    this._photos,
    void Function()? onConsentRequired,
    DateTime Function()? clock,
  }) : _endpoint = backendEndpoint(baseAddress, const ['edge', 'tasks']),
       _codecs = {for (final codec in codecs) codec.type.value: codec},
       _clock = clock ?? DateTime.now,
       _sender = CloudSender(
         transport: transport,
         tokens: tokens,
         onConsentRequired: onConsentRequired,
         clock: clock,
       );

  final String implementationVersion;
  final Uri _endpoint;
  final Map<String, ValueCodec> _codecs;
  final PhotoLoader? _photos;
  final DateTime Function() _clock;
  final CloudSender _sender;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    late final TaskBody body;
    try {
      return await _sender.send(
        endpoint: _endpoint,
        deadline: request.deadline,
        cancellation: request.cancellation,
        prepare: () async {
          body = await TaskBody.prepare(request, _codecs, _photos);
          return body.encode;
        },
        read: (reply) => readTaskReply(
          reply,
          task: request,
          sent: body.correlation,
          codecs: _codecs,
          implementationVersion: implementationVersion,
        ),
        codeOf: (outcome) => outcome.failure?.code,
      );
    } on CloudFailure catch (failure) {
      return _failed(request, failure);
    }
  }

  TaskOutcome _failed(TaskInvocation task, CloudFailure failure) => TaskOutcome(
    correlation: task.correlation,
    status: failure.code == TaskFailureCode.cancelled
        ? TaskResultStatus.cancelled
        : TaskResultStatus.failed,
    reads: task.reads,
    failure: TaskFailure(
      code: failure.code,
      retryable: isRetryableFailure(failure.code),
      retryAfter: failure.retryAfter,
      safeDetail: failure.detail,
    ),
    producedAt: _clock().toUtc(),
    implementationVersion: implementationVersion,
  );
}
