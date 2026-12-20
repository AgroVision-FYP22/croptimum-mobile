import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../budgets.dart';
import '../gate_rejection.dart';
import '../mode/request_profile.dart';
import '../placement_decision.dart';
import '../placement_plan.dart';
import '../replan_trigger.dart';
import 'log_snapshot.dart';

/// One line of the run log (decisions D4 to D6).
///
/// Every record has `type`, `v`, `at` and `runId`. Durations are whole
/// milliseconds (microseconds for search time), energy is millijoules, sizes
/// are bytes and rates are bytes per second. The ratios `batteryLevel` and
/// `failureRate` stay 0 to 1 decimals (see [LogSnapshot]). A value that is not known is left out, never written as
/// zero. Records hold no user text, photos, exact locations or tokens.
sealed class LogRecord {
  /// Stamps a record made at [at] in the run [runId].
  LogRecord({required this.at, required this.runId}) {
    if (!at.isUtc) throw ArgumentError('at must be UTC');
    if (runId.isEmpty) throw ArgumentError('runId must not be empty');
  }

  /// Version of the record layout.
  static const int version = 1;

  /// When the record was made, in UTC.
  final DateTime at;

  /// The run that wrote it.
  final String runId;

  /// Record kind: `mode_decision`, `placement_decision` or `task_outcome`.
  String get type;

  /// The fields of this kind of record, apart from the common ones.
  Map<String, Object?> get fields;

  /// JSON form: the common fields followed by [fields].
  Map<String, Object?> toJson() => {
    'type': type,
    'v': version,
    'at': JsonWrite.toUtcIso(at),
    'runId': runId,
    ...fields,
  };
}

/// The Mode Resolver's decision for one turn.
final class ModeDecisionRecord extends LogRecord {
  /// Records [decision], with what it was made from.
  ModeDecisionRecord({
    required super.at,
    required super.runId,
    required this.turnId,
    required this.preference,
    required this.decision,
    required this.snapshot,
    required this.requestProfile,
    required this.configVersion,
  });

  /// Turn the decision is for.
  final String turnId;

  /// What the user asked for.
  final ModePreference preference;

  /// What the resolver decided.
  final ModeDecision decision;

  /// Device and link readings it used.
  final PlacementSnapshot snapshot;

  /// What it knew about the request.
  final RequestProfile requestProfile;

  /// Version of the placement config it ran with.
  final int configVersion;

  @override
  String get type => 'mode_decision';

  @override
  Map<String, Object?> get fields => {
    'turnId': turnId,
    'preference': preference.wireName,
    'mode': ?decision.mode?.wireName,
    'needsConsent': decision.needsConsent,
    'reasonCodes': decision.reasonCodes,
    'warnings': decision.capabilityWarnings,
    'snapshot': LogSnapshot.toJson(snapshot),
    'requestProfile': requestProfile.toJson(),
    'configVersion': configVersion,
  };
}

/// The Placement Policy's plan for one decision epoch.
final class PlacementDecisionRecord extends LogRecord {
  /// Records [plan], with what it was made from.
  PlacementDecisionRecord({
    required super.at,
    required super.runId,
    required this.turnId,
    required this.epoch,
    required this.trigger,
    required this.mode,
    required this.policy,
    required this.configVersion,
    required this.snapshot,
    required this.budgets,
    required this.searchUs,
    required this.plan,
  }) {
    if (searchUs < 0) throw ArgumentError('searchUs must not be negative');
  }

  /// Turn the plan is for.
  final String turnId;

  /// Decision epoch within the turn.
  final int epoch;

  /// Why placement was asked.
  final ReplanTrigger trigger;

  /// The turn's mode.
  final ExecutionMode mode;

  /// Name of the policy that made the plan.
  final String policy;

  /// Version of the placement config it ran with.
  final int configVersion;

  /// Device and link readings it used.
  final PlacementSnapshot snapshot;

  /// What was left to spend.
  final Budgets budgets;

  /// Time the search took, in microseconds.
  final int searchUs;

  /// The plan itself.
  final PlacementPlan plan;

  @override
  String get type => 'placement_decision';

  @override
  Map<String, Object?> get fields => {
    'turnId': turnId,
    'epoch': epoch,
    'trigger': trigger.wireName,
    'mode': mode.wireName,
    'policy': policy,
    'configVersion': configVersion,
    'snapshot': LogSnapshot.toJson(snapshot),
    'budgets': budgets.toJson(),
    'plansEvaluated': plan.plansEvaluated,
    'searchUs': searchUs,
    'commitNow': [for (final d in plan.commitNow) d.toJson()],
    'tentative': [for (final d in _byTask(plan.tentative)) d.toJson()],
    'blocked': [
      for (final taskId in plan.blockedTaskIds)
        {
          'taskId': taskId,
          'rejections': [
            for (final r in plan.rejections[taskId] ?? const <GateRejection>[])
              r.toJson(),
          ],
        },
    ],
    'estimate': ?plan.estimate?.toJson(),
    'bindingConstraint': plan.bindingConstraint,
    'relaxed': plan.relaxedConstraints,
    'runnerUp': ?plan.runnerUp?.toJson(),
  };

  static List<PlacementDecision> _byTask(Map<String, PlacementDecision> map) =>
      [for (final key in map.keys.toList()..sort()) map[key]!];
}

/// What one task attempt actually cost and returned.
final class TaskOutcomeRecord extends LogRecord {
  /// Records the outcome of the attempt identified by [correlation].
  TaskOutcomeRecord({
    required super.at,
    required super.runId,
    required this.correlation,
    required this.status,
    this.errorCode,
    this.queueMs,
    required this.latencyMs,
    this.energyMj,
    this.bytesUp,
    this.bytesDown,
    this.gate,
    this.topScore,
  }) {
    for (final (value, name) in [
      (queueMs, 'queueMs'),
      (latencyMs, 'latencyMs'),
      (energyMj, 'energyMj'),
      (bytesUp, 'bytesUp'),
      (bytesDown, 'bytesDown'),
    ]) {
      if (value != null && value < 0) {
        throw ArgumentError('$name must not be negative');
      }
    }
    if (gate case final value? when value.isEmpty) {
      throw ArgumentError('gate must not be empty when given');
    }
    if (topScore case final value? when !value.isFinite) {
      throw ArgumentError('topScore must be finite');
    }
    if (errorCode != null && status != TaskStatus.failed) {
      throw ArgumentError('an error code needs a failed status');
    }
  }

  /// Identifies the attempt: turn, task, attempt, operation and implementation.
  final Correlation correlation;

  /// How the attempt ended.
  final TaskStatus status;

  /// Why it failed.
  final TaskErrorCode? errorCode;

  /// Time spent waiting for its lane, in milliseconds.
  final int? queueMs;

  /// Time spent running, in milliseconds.
  final int latencyMs;

  /// Device energy, in millijoules.
  final int? energyMj;

  /// Bytes sent.
  final int? bytesUp;

  /// Bytes received.
  final int? bytesDown;

  /// The classifier's gate outcome, such as `accepted`, if the task has one.
  final String? gate;

  /// The classifier's top score. It ranks candidates and is not a probability.
  final double? topScore;

  @override
  String get type => 'task_outcome';

  @override
  Map<String, Object?> get fields => {
    'turnId': correlation.turnId,
    'taskId': correlation.taskId,
    'attempt': correlation.attempt,
    'op': correlation.op,
    'implId': correlation.implId,
    'site': correlation.site.wireName,
    'status': status.wireName,
    'errorCode': ?errorCode?.wireName,
    'queueMs': ?queueMs,
    'latencyMs': latencyMs,
    'energyMj': ?energyMj,
    'bytesUp': ?bytesUp,
    'bytesDown': ?bytesDown,
    'gate': ?gate,
    'topScore': ?topScore,
  };
}
