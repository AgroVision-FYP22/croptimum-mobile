import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

Claim copyClaim(
  Claim claim, {
  String? id,
  ClaimKind? kind,
  int? start,
  int? end,
  List<String>? taskIds,
  List<Citation>? citations,
  List<BoundValue>? values,
}) => Claim(
  id: id ?? claim.id,
  kind: kind ?? claim.kind,
  start: start ?? claim.start,
  end: end ?? claim.end,
  taskIds: taskIds ?? claim.taskIds,
  citations: citations ?? claim.citations,
  values: values ?? claim.values,
);

Draft copyDraft(
  Draft draft, {
  String? text,
  String? language,
  bool? languageFallback,
  List<Claim>? claims,
}) => Draft(
  text: text ?? draft.text,
  language: language ?? draft.language,
  templateVersion: draft.templateVersion,
  claims: claims ?? draft.claims,
  languageFallback: languageFallback ?? draft.languageFallback,
  reviewed: draft.reviewed,
);

/// Replaces the claims whose index is in [changes].
Draft changeClaims(Draft draft, Map<int, Claim Function(Claim)> changes) =>
    copyDraft(
      draft,
      claims: [
        for (var i = 0; i < draft.claims.length; i++)
          changes.containsKey(i)
              ? changes[i]!(draft.claims[i])
              : draft.claims[i],
      ],
    );

Draft removeClaims(Draft draft, bool Function(Claim) remove) =>
    copyDraft(draft, claims: draft.claims.where((c) => !remove(c)).toList());

/// Adds a new last line with its own claim.
Draft appendLine(
  Draft draft,
  String line, {
  required ClaimKind kind,
  List<String> taskIds = const ['t1'],
  List<Citation> citations = const [],
  List<BoundValue> values = const [],
}) {
  final start = draft.text.length + 1;
  return copyDraft(
    draft,
    text: '${draft.text}\n$line',
    claims: [
      ...draft.claims,
      Claim(
        id: 'extra${draft.claims.length}',
        kind: kind,
        start: start,
        end: start + line.length,
        taskIds: taskIds,
        citations: citations,
        values: values,
      ),
    ],
  );
}

/// The same result with different evidence.
TaskResult withEvidence(TaskResult result, List<EvidenceReference> evidence) =>
    TaskResult(
      correlation: result.correlation,
      status: result.status,
      payload: result.payload,
      reads: result.reads,
      evidence: evidence,
      gaps: result.gaps,
      failure: result.failure,
      outputDigest: result.outputDigest,
      producedAt: result.producedAt,
      implementationVersion: result.implementationVersion,
    );

EvidenceReference copyEvidence(
  EvidenceReference e, {
  DateTime? validFrom,
  DateTime? validUntil,
}) => EvidenceReference(
  id: e.id,
  version: e.version,
  taskId: e.taskId,
  sourceId: e.sourceId,
  sourceVersion: e.sourceVersion,
  kind: e.kind,
  locator: e.locator,
  sha256: e.sha256,
  retrievedAt: e.retrievedAt,
  freshness: e.freshness,
  issuedAt: e.issuedAt,
  validFrom: validFrom ?? e.validFrom,
  validUntil: validUntil ?? e.validUntil,
  region: e.region,
  unit: e.unit,
  uncertainty: e.uncertainty,
);
