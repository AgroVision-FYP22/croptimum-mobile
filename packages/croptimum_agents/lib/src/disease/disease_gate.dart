import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_gate_config.dart';

/// How far the scores for one crop can be relied on.
///
/// [sortedScores] are the crop's scores, highest first. With a single label the
/// second score counts as 0. A photo that is not `ok` can never be accepted: a
/// degraded one is at best uncertain, and a rejected one is out of scope.
///
/// Throws [ArgumentError] for no scores or scores not sorted highest first,
/// since the caller owns that ordering.
DiseaseGate gateFor(
  List<double> sortedScores,
  ImageQuality quality,
  DiseaseGateConfig config,
) {
  if (sortedScores.isEmpty) {
    throw ArgumentError.value(
      sortedScores,
      'sortedScores',
      'must not be empty',
    );
  }
  for (var i = 1; i < sortedScores.length; i++) {
    if (sortedScores[i] > sortedScores[i - 1]) {
      throw ArgumentError.value(
        sortedScores,
        'sortedScores',
        'must be sorted highest first',
      );
    }
  }
  final p1 = sortedScores[0];
  final p2 = sortedScores.length > 1 ? sortedScores[1] : 0.0;
  if (quality == ImageQuality.rejected || p1 < config.rejectBelow) {
    return DiseaseGate.outOfScope;
  }
  if (quality == ImageQuality.ok &&
      p1 >= config.acceptMin &&
      p1 - p2 >= config.marginMin) {
    return DiseaseGate.accepted;
  }
  return DiseaseGate.uncertain;
}
