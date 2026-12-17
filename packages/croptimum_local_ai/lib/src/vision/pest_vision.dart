import 'package:croptimum_contracts/croptimum_contracts.dart';

abstract interface class PestVision {
  Future<PestVisionResult> classify(PestPhoto photo);
}

enum PestVisionFailure { unsuitablePhoto, unavailable, failed }

final class PestVisionResult {
  PestVisionResult.scored({
    required Iterable<PestCandidate> candidates,
    required this.closestClassId,
    required this.similarity,
    required this.agreement,
  }) : candidates = List.unmodifiable(candidates),
       failure = null;

  const PestVisionResult.rejected(this.failure)
    : candidates = const [],
      closestClassId = null,
      similarity = 0,
      agreement = 0;

  final List<PestCandidate> candidates;
  final int? closestClassId;
  final double similarity;
  final int agreement;
  final PestVisionFailure? failure;
}
