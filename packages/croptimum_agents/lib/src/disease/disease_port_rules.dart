import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The task error a failing port call becomes, for both disease workers.
///
/// Only `invalidArgument` means the worker passed a bad value, so only that
/// one is reported to the diagnostic sink.
TaskErrorCode taskErrorCodeFor(PortErrorCode code) => switch (code) {
  PortErrorCode.unavailable => TaskErrorCode.unavailable,
  PortErrorCode.corrupt => TaskErrorCode.badResult,
  PortErrorCode.timeout => TaskErrorCode.timeout,
  PortErrorCode.invalidArgument => TaskErrorCode.interrupted,
};

/// Whether [passages] are what `DiseaseKnowledge.passages` promises: at most
/// [limit], all about [subjectId] and [crop], each from a requested section, in
/// the order of [sections], with no repeated ID and no blank body.
///
/// The pack is untrusted input like any other, so a worker rejects a result
/// that fails this check as `bad_result`.
bool passagesAreValid(
  List<Passage> passages, {
  required String subjectId,
  required Crop crop,
  required List<GuidanceSection> sections,
  required int limit,
}) {
  if (passages.length > limit) return false;
  final seen = <String>{};
  var lastSection = -1;
  for (final passage in passages) {
    final section = sections.indexOf(passage.section);
    final valid =
        passage.subjectId == subjectId &&
        passage.crop == crop &&
        section >= lastSection &&
        section >= 0 &&
        passage.body.trim().isNotEmpty &&
        seen.add(passage.passageId);
    if (!valid) return false;
    lastSection = section;
  }
  return true;
}
