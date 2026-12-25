import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The version the phone registers for every cloud implementation.
const cloudImplementationVersion = 'edge-1';

/// The longest one cloud attempt may take, so that a server that hangs leaves
/// the phone time to do the task itself.
const cloudAttemptLimit = Duration(seconds: 25);

/// The operations the cloud offers, with what one call is expected to cost.
/// These are starting guesses, not measurements. A photo is sent whole, so its
/// size is most of its transfer.
const _cloudCosts = {
  'weather.forecast': (
    latency: Duration(seconds: 3),
    conservative: Duration(seconds: 10),
    transferBytes: 4 * 1024,
    memoryBytes: 1024 * 1024,
  ),
  'disease.identify': (
    latency: Duration(seconds: 10),
    conservative: Duration(seconds: 24),
    transferBytes: 2 * 1024 * 1024,
    memoryBytes: 16 * 1024 * 1024,
  ),
  'disease.lookup': (
    latency: Duration(seconds: 8),
    conservative: Duration(seconds: 20),
    transferBytes: 16 * 1024,
    memoryBytes: 1024 * 1024,
  ),
};

/// Whether the cloud has an implementation of [operation].
bool cloudOffers(OperationId operation) =>
    _cloudCosts.containsKey(operation.value);

/// The cloud side of one turn: which tasks it may take, and whether it has
/// failed. Independent tasks run side by side. Once a failure is known, no new
/// attempt starts in the turn; those already running may finish.
class CloudTurn {
  CloudTurn({
    required this.runner,
    required this.signedIn,
    this.attemptLimit = cloudAttemptLimit,
    this.onLostLink,
  });

  final TaskRunner runner;

  /// Whether the farmer is signed in and has consented, asked at each task.
  final bool Function() signedIn;
  final Duration attemptLimit;

  /// Asked when a task's connection was lost, before the phone takes it over:
  /// true once the same request may be sent again. [until] is when the attempt
  /// ends. Null never waits.
  final Future<bool> Function(
    OperationId operation,
    DateTime until,
    Future<void> cancellation,
  )?
  onLostLink;

  TaskFailureCode? _failedWith;

  /// Records a failure, after which the turn starts nothing new in the cloud.
  void fail(TaskFailureCode code) => _failedWith = code;

  /// Why the cloud cannot take a task now, or null when it can.
  String? get unready {
    if (!signedIn()) return 'not signed in, or consent is missing';
    if (_failedWith != null) return 'the cloud failed earlier in this turn';
    return null;
  }

  /// [registrations] with a cloud implementation beside the phone's for each
  /// operation the cloud offers. The operations themselves do not change, so
  /// neither does the Planner's prompt.
  List<AgentRegistration> extend(List<AgentRegistration> registrations) => [
    for (final registration in registrations) _extend(registration),
  ];

  AgentRegistration _extend(AgentRegistration registration) {
    final offered = [
      for (final local in registration.descriptors)
        if (_cloudCosts.containsKey(local.operationId.value))
          ImplementationDescriptor(
            implementationId: '${local.operationId.value}.cloud',
            operationId: local.operationId,
            site: ExecutionSite.cloud,
            contractVersion: local.contractVersion,
            implementationVersion: cloudImplementationVersion,
            supportedLocales: local.supportedLocales,
            privacyClasses: local.privacyClasses,
          ),
    ];
    if (offered.isEmpty) return registration;
    final operations = {
      for (final descriptor in offered)
        descriptor.implementationId: descriptor.operationId.value,
    };
    return AgentRegistration(
      specs: registration.specs,
      descriptors: [...registration.descriptors, ...offered],
      estimate: (implementationId, now) {
        final operation = operations[implementationId];
        if (operation == null) {
          return registration.estimate(implementationId, now);
        }
        final cost = _cloudCosts[operation]!;
        return ImplementationCostEstimate(
          implementationId: implementationId,
          observedAt: now,
          estimatedLatency: cost.latency,
          conservativeLatency: cost.conservative,
          estimatedTransferBytes: cost.transferBytes,
          estimatedPeakMemoryBytes: cost.memoryBytes,
          qualityLoss: 0,
        );
      },
      runner: _BySite(
        local: registration.runner,
        cloud: _CloudAttempts(this, {
          for (final spec in registration.specs) spec.id: spec.outputType,
        }),
      ),
      codecs: registration.codecs,
      renderers: registration.renderers,
      payloadViews: registration.payloadViews,
      roster: registration.roster,
      keywordOperations: registration.keywordOperations,
    );
  }

  Future<TaskOutcome> _attempt(
    TaskInvocation request,
    ValueType? expected,
  ) async {
    final earlier = _failedWith;
    // Placed before the failure was known, but not yet sent.
    if (earlier != null) {
      return _toPhone(request, earlier, 'The cloud failed earlier.');
    }
    // The runner waits a little past the deadline it is given.
    final limit = DateTime.now().add(attemptLimit - cloudReplyGrace);
    final sent = TaskInvocation(
      correlation: request.correlation,
      inputs: request.inputs,
      reads: request.reads,
      deadline: limit.isBefore(request.deadline) ? limit : request.deadline,
      locale: request.locale,
      cancellation: request.cancellation,
    );
    var outcome = await runner.run(sent);
    if (outcome.failure?.code == TaskFailureCode.network &&
        await (onLostLink?.call(
              request.correlation.operationId,
              sent.deadline.add(cloudReplyGrace),
              request.cancellation,
            ) ??
            Future.value(false))) {
      outcome = await runner.run(sent);
    }
    final failure = outcome.failure;
    if (failure?.code == TaskFailureCode.cancelled) return outcome;
    if (failure != null) {
      _failedWith = failure.code;
      return _toPhone(request, failure.code, failure.safeDetail);
    }
    // The executor would refuse this for good, so it is caught here.
    final type = outcome.payload?.type;
    if (type != null && type != expected) {
      _failedWith = TaskFailureCode.badResult;
      return _toPhone(
        request,
        TaskFailureCode.badResult,
        'The reply is of another kind.',
      );
    }
    return outcome;
  }

  /// A failure the executor retries, so that the phone gets the task. A wait
  /// the server asked for is dropped: the phone need not observe it.
  TaskOutcome _toPhone(
    TaskInvocation request,
    TaskFailureCode code,
    String? detail,
  ) => TaskOutcome(
    correlation: request.correlation,
    status: TaskResultStatus.failed,
    reads: request.reads,
    failure: TaskFailure(code: code, retryable: true, safeDetail: detail),
    producedAt: DateTime.now().toUtc(),
    implementationVersion: cloudImplementationVersion,
  );
}

/// Calls the runner of the site the task was placed on.
class _BySite implements TaskRunner {
  const _BySite({required this.local, required this.cloud});

  final TaskRunner local;
  final TaskRunner cloud;

  @override
  Future<TaskOutcome> run(TaskInvocation request) =>
      request.correlation.site == ExecutionSite.cloud
      ? cloud.run(request)
      : local.run(request);
}

class _CloudAttempts implements TaskRunner {
  const _CloudAttempts(this.turn, this.outputTypes);

  final CloudTurn turn;
  final Map<OperationId, ValueType> outputTypes;

  @override
  Future<TaskOutcome> run(TaskInvocation request) =>
      turn._attempt(request, outputTypes[request.correlation.operationId]);
}
