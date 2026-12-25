import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../findings/select_findings.dart';
import 'verbatim_payload.dart';

/// Every line of the accepted results that must reach the farmer word for word,
/// such as a product with its dose. No language model may write or reword one.
///
/// A cloud result holds them in its findings, a local one in its payload.
List<String> doseLinesOf(WorkflowSnapshot snapshot) => [
  for (final MapEntry(key: taskId, value: result)
      in snapshot.acceptedResults.entries)
    ...doseLinesOfResult(result, holdDoses: holdsDoses(snapshot, taskId)),
];

List<String> doseLinesOfResult(TaskOutcome result, {bool holdDoses = false}) {
  if (result.findings.isNotEmpty) {
    return [
      for (final f in selectFindings(
        result.findings,
        holdDoses: holdDoses,
      ).findings)
        if (f.isDose) f.line,
    ];
  }
  return switch (result.payload?.value) {
    final VerbatimPayload payload => payload.verbatimLines,
    _ => const [],
  };
}
