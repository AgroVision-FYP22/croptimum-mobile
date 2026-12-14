import 'dart:math' as math;

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'vision_manifest.dart';

/// Scores for the labels in [visualLabelByIndex] only, renormalised to sum to
/// one, highest first. Ties keep output order. [raw] is the whole output.
List<LabelScore> scoreLabels(
  List<double> raw,
  OutputSpec output,
  Map<int, String> visualLabelByIndex,
) {
  final indices = visualLabelByIndex.keys.toList()..sort();
  if (indices.isEmpty) throw ArgumentError('no labels to score');
  final values = [
    for (final index in indices)
      switch (output.dtype) {
        TensorDtype.int8 => (raw[index] - output.zeroPoint) * output.scale,
        TensorDtype.float32 => raw[index],
      },
  ];
  if (values.any((value) => !value.isFinite)) {
    throw PortException(PortErrorCode.corrupt, 'output is not finite');
  }
  final List<double> weights;
  switch (output.activation) {
    case OutputActivation.logits:
      // Softmax over the kept logits equals a full softmax, then masking.
      final highest = values.reduce(math.max);
      weights = [for (final value in values) math.exp(value - highest)];
    case OutputActivation.softmax:
      weights = values;
  }
  final total = weights.fold(0.0, (sum, weight) => sum + weight);
  if (total <= 0 || weights.any((weight) => weight < 0)) {
    throw PortException(PortErrorCode.corrupt, 'output is not a distribution');
  }
  final order = [for (var i = 0; i < indices.length; i++) i]
    ..sort((a, b) {
      final byWeight = weights[b].compareTo(weights[a]);
      return byWeight != 0 ? byWeight : a.compareTo(b);
    });
  return [
    for (final i in order)
      LabelScore(
        visualLabel: visualLabelByIndex[indices[i]]!,
        score: math.min(weights[i] / total, 1),
      ),
  ];
}
