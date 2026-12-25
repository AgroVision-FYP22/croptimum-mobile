import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'link_history_store.dart';
import 'placed_turn.dart';
import 'placement_observations.dart';

/// Places each step of a hybrid turn by its expected cost (ADR 0027), with
/// `--dart-define=CROPTIMUM_PLACEMENT=cost`. A release build never does.
const costPlacementSwitch =
    !kReleaseMode && String.fromEnvironment('CROPTIMUM_PLACEMENT') == 'cost';

/// The longest the phone waits for a plan from the cloud.
const cloudPlanLimit = Duration(seconds: 10);

/// Where the app keeps its copies of the two settings files of
/// `croptimum_orchestration`.
const costPolicyAsset = 'assets/placement/cost_policy.v1.json';
const turnRouterAsset = 'assets/placement/turn_router.v1.json';

/// What cost placement keeps across turns: its settings, the link history and
/// what it has learnt about the server.
class CostPlacement {
  CostPlacement({
    required this.config,
    required TurnRouterConfig router,
    required this.store,
    this.planLimit = cloudPlanLimit,
  }) : signs = QuestionSigns(router);

  /// Reads the settings from the app's assets.
  static Future<CostPlacement> load({
    required AssetBundle bundle,
    required LinkHistoryStore store,
  }) async => CostPlacement(
    config: CostPolicyConfig.parse(await bundle.loadString(costPolicyAsset)),
    router: TurnRouterConfig.parse(await bundle.loadString(turnRouterAsset)),
    store: store,
  );

  final CostPolicyConfig config;
  final QuestionSigns signs;
  final LinkHistoryStore store;
  final Duration planLimit;

  /// Set when the server has no route for plans, so it is not asked again
  /// until the app restarts.
  bool cloudPlansMissing = false;

  late final Future<LinkHistory> _history = store.read();

  /// The placement of one hybrid turn. [elapsed] has been running since the
  /// farmer sent the question.
  Future<PlacedTurn> begin({
    required PlacementObservationSource observations,
    required SlmInference? inference,
    required bool phoneModelInstalled,
    required ExecutionPermissions permissions,
    required QuestionFacts question,
    required Stopwatch elapsed,
    required Duration pollInterval,
    required DateTime Function() clock,
  }) async => PlacedTurn(
    placement: this,
    history: await _history,
    observations: observations,
    inference: inference,
    phoneModelInstalled: phoneModelInstalled,
    permissions: permissions,
    question: question,
    elapsed: elapsed,
    pollInterval: pollInterval,
    clock: clock,
  );

  /// Counts a question that was asked while the link was down. The phone did
  /// not watch the link for it.
  Future<void> startedOffline(PlacementObservations seen) async {
    final history = await _history;
    history.add(
      mbps: uploadMbpsOf(seen) ?? assumedUploadMbps,
      drops: 0,
      seconds: 0,
      startedOffline: true,
    );
    await store.write(history);
  }
}
