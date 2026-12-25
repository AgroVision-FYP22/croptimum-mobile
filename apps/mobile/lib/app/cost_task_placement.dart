import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'cloud_first_placement.dart';
import 'placed_turn.dart';

/// Places a task of a hybrid turn where the cost policy chose, when every
/// check of the Placement Policy allows it, and otherwise at the other site.
/// Other turns are placed by the Placement Policy unchanged.
class CostTaskPlacementPolicy extends TaskPlacementPolicy {
  CostTaskPlacementPolicy(this.turn);

  final PlacedTurn turn;

  @override
  TaskPlacementDecision select(PlacementRequest request) {
    if (request.turn.mode != ExecutionMode.hybrid) return super.select(request);
    final operation = request.task.operationId;
    final site = turn.preferredSite(
      request.task.id,
      request.turn.revision,
      stepOf(operation),
    );
    final chosen = super.select(placementAt(request, site));
    if (chosen.status == PlacementStatus.selected) return chosen;
    turn.refused(operation, site, chosen.reason ?? 'unavailable');
    final other = super.select(
      placementAt(
        request,
        site == ExecutionSite.cloud ? ExecutionSite.local : ExecutionSite.cloud,
      ),
    );
    if (other.status == PlacementStatus.selected) return other;
    // Neither can run: the phone's reason says what would help.
    return site == ExecutionSite.local ? chosen : other;
  }
}
