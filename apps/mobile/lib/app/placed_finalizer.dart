import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'cloud_finalizer.dart';
import 'placed_turn.dart';

/// Has the Synthesizer and the Judge run at the one place the cost policy
/// chooses: the cloud, the phone, or neither, which leaves the checked facts.
/// They stay two calls, one after the other.
class PlacedFinalizer implements WorkflowFinalizer {
  PlacedFinalizer({
    required this.turn,
    required this.phone,
    required this.gate,
    required this.plan,
    required this.question,
    CloudFirstFinalizer Function(WorkflowFinalizer otherwise)? inCloud,
  }) {
    _cloud = inCloud?.call(_OffCloud(this));
  }

  final PlacedTurn turn;

  /// The phone's own finalizer, and the check of the facts alone.
  final WorkflowFinalizer phone;
  final WorkflowFinalizer gate;
  final ValidatedPlan plan;
  final String question;

  /// Null in a turn that stays on the phone.
  late final CloudFirstFinalizer? _cloud;

  /// Where the answer, or the reason for none, was written. Null until then.
  ExecutionSite? get writtenBy => _writtenBy;
  ExecutionSite? _writtenBy;

  /// What last ran, which is not the choice when the cloud failed.
  StepPlace? _ran;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final timer = Stopwatch()..start();
    final cloud = _cloud;
    final obstacle = cloud == null
        ? 'a phone turn'
        : cloudObstacle(
            cloud: cloud.cloud,
            plan: plan,
            snapshot: snapshot,
            question: question,
          );
    final chosen = await turn.answerPlace(hybrid: obstacle == null);
    _ran = null;
    final FinalizationProposal proposal;
    if (chosen == StepPlace.cloud) {
      proposal = await cloud!.synthesizeAndJudge(
        snapshot: snapshot,
        gaps: gaps,
        locale: locale,
        deadline: deadline,
        cancellation: cancellation,
      );
      _writtenBy = cloud.writtenBy;
      _ran ??= StepPlace.cloud;
    } else {
      proposal = await _here(chosen).synthesizeAndJudge(
        snapshot: snapshot,
        gaps: gaps,
        locale: locale,
        deadline: deadline,
        cancellation: cancellation,
      );
      _ran = chosen;
      _writtenBy = proposal.decision == JudgeDecision.revise
          ? null
          : ExecutionSite.local;
    }
    turn.answered(
      chosen: chosen,
      obstacle: obstacle,
      site: _ran,
      took: timer.elapsed,
    );
    return proposal;
  }

  WorkflowFinalizer _here(StepPlace place) =>
      place == StepPlace.facts ? gate : phone;
}

/// Asked when the cloud wrote nothing: the policy chooses again without it.
class _OffCloud implements WorkflowFinalizer {
  const _OffCloud(this.owner);

  final PlacedFinalizer owner;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final place = await owner.turn.answerPlace(hybrid: false);
    owner._ran = place;
    return owner
        ._here(place)
        .synthesizeAndJudge(
          snapshot: snapshot,
          gaps: gaps,
          locale: locale,
          deadline: deadline,
          cancellation: cancellation,
        );
  }
}
