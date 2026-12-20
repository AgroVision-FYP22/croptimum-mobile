import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'log/log_records.dart';
import 'log/placement_log_sink.dart';
import 'mode/request_profile.dart';
import 'placement_context.dart';
import 'placement_plan.dart';
import 'placement_policy.dart';

/// What the Executor calls to record decisions and outcomes.
///
/// It builds the records, stamps them with the clock and the run, and hands
/// them to the sink. The Executor calls [flush] at the end of each turn.
final class PlacementTelemetry {
  /// Creates telemetry for run [runId], which ran with config [configVersion].
  PlacementTelemetry({
    required this._sink,
    required this._clock,
    required this.runId,
    required this.configVersion,
  }) {
    if (runId.isEmpty) throw ArgumentError('runId must not be empty');
  }

  /// The run every record belongs to.
  final String runId;

  /// Version of the placement config the run uses.
  final int configVersion;

  final PlacementLogSink _sink;
  final Clock _clock;

  /// Records the Mode Resolver's [decision] for [turnId].
  void recordMode({
    required String turnId,
    required ModePreference preference,
    required ModeDecision decision,
    required PlacementSnapshot snapshot,
    required RequestProfile profile,
  }) => _sink.write(
    ModeDecisionRecord(
      at: _clock.nowUtc(),
      runId: runId,
      turnId: turnId,
      preference: preference,
      decision: decision,
      snapshot: snapshot,
      requestProfile: profile,
      configVersion: configVersion,
    ),
  );

  /// Asks [policy] for a plan for [context], times it with the monotonic clock
  /// and records it. Exactly one record is written for each call; if the policy
  /// throws, nothing is written. Prefer this to calling [recordPlacement] by
  /// hand, or wrap the policy in a `RecordingPlacementPolicy`.
  PlacementPlan planAndRecord(
    PlacementPolicy policy,
    PlacementContext context,
  ) {
    final started = _clock.elapsed;
    final plan = policy.plan(context);
    recordPlacement(
      policy: policy,
      context: context,
      plan: plan,
      searchUs: (_clock.elapsed - started).inMicroseconds,
    );
    return plan;
  }

  /// Records [plan], which [policy] made from [context] in [searchUs]
  /// microseconds. Throws [StateError] and writes nothing if the plan does not
  /// belong to the context's turn and epoch.
  void recordPlacement({
    required PlacementPolicy policy,
    required PlacementContext context,
    required PlacementPlan plan,
    required int searchUs,
  }) {
    final expected = '${context.turnId}#${context.epoch}';
    if (plan.planId != expected) {
      throw StateError('plan ${plan.planId} does not belong to $expected');
    }
    _sink.write(
      PlacementDecisionRecord(
        at: _clock.nowUtc(),
        runId: runId,
        turnId: context.turnId,
        epoch: context.epoch,
        trigger: context.trigger,
        mode: context.mode,
        policy: policy.name,
        configVersion: configVersion,
        snapshot: context.snapshot,
        budgets: context.budgets,
        searchUs: searchUs,
        plan: plan,
      ),
    );
  }

  /// Records how the attempt identified by [correlation] ended.
  void recordOutcome({
    required Correlation correlation,
    required TaskStatus status,
    TaskErrorCode? errorCode,
    int? queueMs,
    required int latencyMs,
    int? energyMj,
    int? bytesUp,
    int? bytesDown,
    String? gate,
    double? topScore,
  }) => _sink.write(
    TaskOutcomeRecord(
      at: _clock.nowUtc(),
      runId: runId,
      correlation: correlation,
      status: status,
      errorCode: errorCode,
      queueMs: queueMs,
      latencyMs: latencyMs,
      energyMj: energyMj,
      bytesUp: bytesUp,
      bytesDown: bytesDown,
      gate: gate,
      topScore: topScore,
    ),
  );

  /// Completes when the records so far are written. Call it at turn end.
  Future<void> flush() => _sink.flush();
}
