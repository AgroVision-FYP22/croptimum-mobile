import 'package:croptimum_contracts/croptimum_contracts.dart';

abstract interface class PestKnowledge {
  Future<PestEvidence?> byClass(int classId, String question);
  Future<PestNamedEvidence> byName(String name, String question);
}

final class PestNamedEvidence {
  const PestNamedEvidence({required this.nameFound, this.evidence});
  final bool nameFound;
  final PestEvidence? evidence;
}

enum PestKnowledgeFailure implements Exception { unavailable, failed }
