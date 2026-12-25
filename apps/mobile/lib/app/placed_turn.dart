import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart' show photoValueType;
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'cloud_tasks.dart';
import 'cost_placement.dart';
import 'placement_observations.dart';
import 'turn_timing.dart';

/// Used in the cost formula when the phone has not measured the link. The
/// record keeps them as unknown.
const assumedRoundTripSeconds = 0.12;
const assumedUploadMbps = 1.4;

/// What the question and its inputs say before it is planned. The record keeps
/// no words of it.
typedef QuestionFacts = ({
  String text,
  bool hasPhoto,
  int photoBytes,
  int placeCount,
});

double? uploadMbpsOf(PlacementObservations seen) {
  final bytes = seen.uploadBytesPerSecond;
  return bytes == null || bytes <= 0 ? null : bytes * 8 / 1e6;
}

/// The cost table of an operation, or null when the policy has none for it.
TurnStep? stepOf(OperationId operation) => switch (operation.value) {
  final value when value.startsWith('disease.') => TurnStep.disease,
  final value when value.startsWith('weather.') => TurnStep.weather,
  _ => null,
};

/// The gaps of a phone result that the cloud may be able to fill.
const _gapsForCloud = {
  'disease.ambiguous_topic',
  'disease.unknown_topic',
  'disease.photo_check_missing',
  'forecast_unavailable',
};

/// The placement of one hybrid turn: it describes the turn to [CostPolicy],
/// holds what was decided and writes the record of it. The phone keeps the
/// turn throughout.
///
/// The record holds codes and numbers only, never the farmer's words, place,
/// crop or answer.
class PlacedTurn {
  PlacedTurn({
    required this.placement,
    required LinkHistory history,
    required this.observations,
    required this.inference,
    required this.phoneModelInstalled,
    required this.permissions,
    required this.question,
    required this.elapsed,
    required this.pollInterval,
    required this.clock,
  }) : _history = history,
       policy = CostPolicy(placement.config, history),
       _kindBefore = _kindOf(
         placement.signs.kind(question.text, hasPhoto: question.hasPhoto),
       ),
       _signs = placement.signs.read(
         question.text,
         hasPhoto: question.hasPhoto,
         placeCount: question.placeCount,
       ) {
    _kind = _kindBefore;
  }

  final CostPlacement placement;
  final CostPolicy policy;
  final PlacementObservationSource observations;
  final SlmInference? inference;
  final bool phoneModelInstalled;
  final ExecutionPermissions permissions;
  final QuestionFacts question;
  final Stopwatch elapsed;
  final Duration pollInterval;
  final DateTime Function() clock;

  final LinkHistory _history;
  final TopicKind _kindBefore;
  final Set<HardSign> _signs;
  late TopicKind _kind;

  /// The cloud side of the turn, or null when the turn stays on the phone.
  CloudTurn? cloud;

  /// How the question is run. Null when no way is allowed.
  StartChoice? choice;

  String? _modelRefused;
  StepPlace? _plannedBy;
  bool _planFailed = false;
  var _drops = 0;
  double? _mbps;

  Map<TurnStep, StepPlace> _places = const {};
  final _barredTasks = <String>{};

  /// The tasks that have had their one run in the cloud.
  final _rerunTasks = <String>{};
  final _rerunSteps = <TurnStep>{};

  /// Keyed by revision too: a task the Judge sends back is worked again.
  final _kept = <(int, String), TaskOutcome>{};

  Map<String, Object?>? _seen;
  Map<String, Object?> _startCosts = const {};
  final _startRefused = <String, String>{};
  Map<String, Object?>? _planner;
  String? _cloudPlanFailure;
  bool? _emergency;
  Map<String, Object?>? _workers;
  final _refused = <Map<String, Object?>>[];
  final _refusedKeys = <String>{};
  final _attempts = <Map<String, Object?>>[];
  final _reruns = <Map<String, Object?>>[];
  final _lost = <Map<String, Object?>>[];
  Map<String, Object?>? _answer;
  String? _cloudAnswerFailure;
  Map<String, Object?>? _record;

  bool get phoneModelAllowed => _modelRefused == null;

  static TopicKind _kindOf(QuestionKind kind) => switch (kind) {
    QuestionKind.photo || QuestionKind.namedDisease => TopicKind.disease,
    QuestionKind.weather => TopicKind.weather,
    QuestionKind.photoAndWeather ||
    QuestionKind.namedDiseaseAndWeather => TopicKind.both,
  };

  /// The turn as it is now. Once the phone model was refused it stays refused.
  Future<TurnSituation> situation({
    required bool hybrid,
    Set<TurnStep> reported = const {},
  }) async {
    final seen = await observations.read(clock());
    final host = inference;
    final loaded = host is LocalSlmHost && host.modelLoaded;
    final heat = switch (seen.thermalState) {
      ThermalState.nominal => 1.0,
      ThermalState.light => 1.05,
      ThermalState.moderate => 1.10,
      _ => null,
    };
    _modelRefused ??= _whyNoPhoneModel(seen, loaded: loaded, heat: heat);
    final mbps = uploadMbpsOf(seen);
    _mbps = mbps ?? _mbps;
    final rtt = seen.roundTripTime;
    _seen ??= {
      'linkUp': seen.networkConnected,
      'roundTripMs': rtt?.inMilliseconds,
      'uploadMbps': mbps,
      'freeMemoryBytes': seen.availableMemoryBytes > 0
          ? seen.availableMemoryBytes
          : null,
      'batteryFraction': seen.batteryFraction,
      'charging': seen.isCharging,
      'heat': seen.thermalState == ThermalState.unavailable
          ? null
          : seen.thermalState.name,
      'phoneModelLoaded': loaded,
    };
    final resident = host is LocalSlmHost ? host.loadedRoles : <SlmRole>{};
    return TurnSituation(
      kind: _kind,
      looksHard: _signs.isNotEmpty,
      phoneModelAllowed: phoneModelAllowed,
      linkUp: seen.networkConnected,
      roundTripSeconds: rtt == null
          ? assumedRoundTripSeconds
          : rtt.inMicroseconds / 1e6,
      uploadMbps: mbps ?? assumedUploadMbps,
      photoBytes: permissions.shareImage ? question.photoBytes.toDouble() : 0,
      heatFactor: heat ?? 1,
      coldRoles: {
        if (!resident.contains(SlmRole.planner)) TurnStep.planner,
        if (!resident.contains(SlmRole.synthesizer)) TurnStep.synthesizer,
        if (!resident.contains(SlmRole.judge)) TurnStep.judge,
      },
      elapsedSeconds: elapsed.elapsedMicroseconds / 1e6,
      drops: _drops,
      plannedBy: _plannedBy,
      planFailed: _planFailed,
      reported: reported,
      hybrid: hybrid,
    );
  }

  String? _whyNoPhoneModel(
    PlacementObservations seen, {
    required bool loaded,
    required double? heat,
  }) {
    if (inference == null || !phoneModelInstalled) return 'no phone model';
    final config = placement.config;
    // A loaded model has already been taken out of the free memory.
    if (!loaded && seen.availableMemoryBytes < config.minFreeMemoryBytes) {
      return 'not enough free memory';
    }
    if (seen.isCharging != true) {
      final battery = seen.batteryFraction;
      if (battery == null) return 'the battery level is unknown';
      if (battery <= config.minBatteryFraction) return 'the battery is low';
    }
    if (heat == null) {
      return seen.thermalState == ThermalState.unavailable
          ? 'the heat level is unknown'
          : 'the phone is too hot';
    }
    return null;
  }

  /// Picks the cheapest way to run the question among those allowed.
  Future<StartChoice?> chooseStart() async {
    final x = await situation(hybrid: true);
    final costs = policy.startCosts(x);
    final noCloudPlan = question.text.trim().isEmpty
        ? 'there is no question'
        : placement.cloudPlansMissing
        ? 'the server does not make plans'
        : question.placeCount > 0 && !permissions.shareLocation
        ? 'the question names a place and location is not shared'
        : cloud?.unready;
    _startRefused.addAll({
      StartChoice.cloudTurn.key: 'not built: the app has no cloud-owned turn',
      StartChoice.cloudPlan.key: ?noCloudPlan,
      if (_modelRefused case final reason?) ...{
        StartChoice.phonePlan.key: reason,
        StartChoice.phoneOnly.key: reason,
      },
    });
    _startCosts = {
      for (final MapEntry(:key, :value) in costs.entries) key.key: value,
    };
    return choice = CostPolicy.cheapestStart(costs, {
      for (final way in StartChoice.values)
        if (!_startRefused.containsKey(way.key)) way,
    });
  }

  /// The phone's Planner was asked and failed, or wrote a plan that is wrong.
  void phonePlanFailed() => _planFailed = true;

  void cloudPlanReplied({required bool emergency}) => _emergency = emergency;

  /// The cloud gave no usable plan. [code] says why.
  void cloudPlanRejected(String code) => _cloudPlanFailure = code;

  /// How planning ended. [by] is null when the keyword rules planned or
  /// nothing did.
  void planningDone(StepPlace? by, Duration took) {
    _plannedBy = by;
    _planner = {
      'place': by?.name,
      'ms': took.inMilliseconds,
      'cloudFailure': _cloudPlanFailure,
    };
  }

  /// Takes the kind from the plan and places the specialists, both together.
  Future<void> placeWorkers(ValidatedPlan plan) async {
    final steps = {for (final task in plan.tasks) ?stepOf(task.operationId)};
    if (steps.isNotEmpty) {
      _kind = steps.length > 1
          ? TopicKind.both
          : steps.single == TurnStep.disease
          ? TopicKind.disease
          : TopicKind.weather;
    }
    for (final task in plan.tasks) {
      if (_mayNotLeave(task)) _barredTasks.add(task.id);
    }
    final unready = cloud == null ? 'a phone turn' : cloud!.unready;
    final phoneOnly = {
      for (final step in steps)
        if (unready != null ||
            plan.tasks
                .where((task) => stepOf(task.operationId) == step)
                .every((task) => _barredTasks.contains(task.id)))
          step,
    };
    final x = await situation(hybrid: cloud != null);
    _places = policy.specialists(x, phoneOnly: phoneOnly);
    _workers = {
      'places': {for (final step in steps) step.name: _places[step]?.name},
      'phoneOnly': [for (final step in phoneOnly) step.name],
    };
  }

  bool _mayNotLeave(ValidatedTask task) => task.inputs.values.any(
    (binding) =>
        binding.sourceKind != InputSourceKind.absentOptional &&
        (binding.valueType == photoValueType && !permissions.shareImage ||
            binding.valueType == locationValueType &&
                !permissions.shareLocation),
  );

  /// The site placement tries first for a task. The phone is tried first for
  /// an operation the policy has no table for.
  ExecutionSite preferredSite(String taskId, int revision, TurnStep? step) =>
      _kept.containsKey((revision, taskId)) || _places[step] == StepPlace.cloud
      ? ExecutionSite.cloud
      : ExecutionSite.local;

  void refused(OperationId operation, ExecutionSite site, String reason) {
    if (!_refusedKeys.add('${operation.value}|${site.name}|$reason')) return;
    _refused.add({
      'operation': operation.value,
      'site': site.name,
      'reason': reason,
    });
  }

  /// One run of a task, at the site it really ran. [outcome] is null when the
  /// runner threw.
  void attempted(
    TaskCorrelation correlation,
    Duration took,
    TaskOutcome? outcome,
  ) => _attempts.add({
    'operation': correlation.operationId.value,
    'site': correlation.site.name,
    'implementation': correlation.implementationId,
    'ms': took.inMilliseconds,
    'status': outcome?.status.name,
    'failure': outcome?.failure?.code.name,
    'gaps': outcome?.gaps,
  });

  /// The phone result set aside while the cloud tries the task, or null.
  TaskOutcome? keptResult(TaskCorrelation correlation) {
    final taskId = correlation.taskId;
    final kept = _kept[(correlation.revision, taskId)];
    if (kept != null) {
      for (final rerun in _reruns) {
        if (rerun['taskId'] == taskId) rerun['keptPhoneResult'] = true;
      }
    }
    return kept;
  }

  /// Whether the cloud should try a task the phone could not do, once. The
  /// phone's [outcome] is then kept in case the cloud cannot do it either.
  Future<bool> runsAgain(TaskInvocation request, TaskOutcome outcome) async {
    final correlation = request.correlation;
    final step = stepOf(correlation.operationId);
    final cloud = this.cloud;
    final failure = outcome.failure?.code;
    final gaps = outcome.gaps.where(_gapsForCloud.contains).toList();
    final failed =
        failure != null &&
        failure != TaskFailureCode.cancelled &&
        failure != TaskFailureCode.invalidInput;
    if (step == null || cloud == null || gaps.isEmpty && !failed) return false;
    // A later attempt would leave no attempt to give the kept result back.
    if (correlation.attempt != 1 ||
        cloud.unready != null ||
        _rerunTasks.contains(correlation.taskId) ||
        !permissions.allowCloudDelegation ||
        !cloudOffers(correlation.operationId) ||
        _barredTasks.contains(correlation.taskId) ||
        request.deadline.difference(DateTime.now()) <= cloud.attemptLimit ||
        !policy.runsAgainInCloud(
          await situation(hybrid: true, reported: {step}),
          step,
        )) {
      return false;
    }
    _kept[(correlation.revision, correlation.taskId)] = outcome;
    _rerunTasks.add(correlation.taskId);
    _rerunSteps.add(step);
    _reruns.add({
      'taskId': correlation.taskId,
      'operation': correlation.operationId.value,
      'gaps': gaps,
      'failure': failure?.name,
      'keptPhoneResult': false,
    });
    return true;
  }

  /// After a cloud call lost its connection: true when the link is back, or
  /// was never seen to be down, and the policy prefers sending the same
  /// request again. It waits at most as long as the outage is expected to
  /// last, and never past [until].
  Future<bool> waitForLink(
    TurnStep? step,
    DateTime until,
    Future<void> cancellation,
  ) async {
    _drops++;
    final waited = Stopwatch()..start();
    var resend = false;
    var cancelled = false;
    unawaited(cancellation.then((_) => cancelled = true));
    if (step != null) {
      final x = await situation(
        hybrid: true,
        reported: {if (_rerunSteps.contains(step)) step},
      );
      if (policy.waitsForLink(x, step)) {
        final outage = Duration(
          milliseconds: (policy.expectedOutage(x) * 1000).round(),
        );
        final expected = DateTime.now().add(outage);
        final limit = expected.isBefore(until) ? expected : until;
        while (!cancelled) {
          final now = DateTime.now();
          if ((await observations.read(clock())).networkConnected) {
            resend = now.isBefore(until.subtract(const Duration(seconds: 1)));
            break;
          }
          if (!now.isBefore(limit)) break;
          await Future.any([Future<void>.delayed(pollInterval), cancellation]);
        }
      }
    }
    resend = resend && !cancelled;
    _lost.add({
      'step': step?.name,
      'waitedMs': waited.elapsedMilliseconds,
      'sentAgain': resend,
    });
    return resend;
  }

  /// Where the Synthesizer and the Judge both run.
  Future<StepPlace> answerPlace({required bool hybrid}) async =>
      policy.answer(await situation(hybrid: hybrid));

  /// Why the cloud wrote no answer.
  void cloudAnswerFailed(TaskFailureCode code) =>
      _cloudAnswerFailure = code.name;

  /// The answer step ended: [chosen] is what the policy picked and [site] what
  /// really ran.
  void answered({
    required StepPlace chosen,
    required String? obstacle,
    required StepPlace? site,
    required Duration took,
  }) => _answer = {
    'chosen': chosen.name,
    'obstacle': obstacle,
    'cloudFailure': _cloudAnswerFailure,
    'site': site?.name,
    'ms': took.inMilliseconds,
  };

  /// Ends the turn once: adds it to the link history and returns the record.
  Future<Map<String, Object?>> finish() async {
    if (_record case final record?) return record;
    final record = _record = {
      'policyVersion': placement.config.version,
      'kind': {'before': _kindBefore.name, 'after': _kind.name},
      'signs': [for (final sign in _signs) sign.name],
      'seen': _seen,
      'phoneModelRefused': _modelRefused,
      'startCosts': _startCosts,
      'startRefused': _startRefused,
      'choice': choice?.key,
      'planner': _planner,
      'emergency': _emergency,
      'workers': _workers == null ? null : {..._workers!, 'refused': _refused},
      'attempts': _attempts,
      'reruns': [
        for (final rerun in _reruns) {...rerun}..remove('taskId'),
      ],
      'lostCalls': _lost,
      'answer': _answer,
      // The server does not report them.
      'tokens': null,
      'totalMs': elapsed.elapsedMilliseconds,
    };
    logTurnTiming('placement', record);
    // With nothing sent to the cloud, the link was not watched.
    _history.add(
      mbps: _mbps ?? assumedUploadMbps,
      drops: _drops,
      seconds: choice == StartChoice.phoneOnly
          ? 0
          : elapsed.elapsedMicroseconds / 1e6,
      startedOffline: false,
    );
    await placement.store.write(_history);
    return record;
  }
}
