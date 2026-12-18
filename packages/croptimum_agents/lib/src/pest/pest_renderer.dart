import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../synthesis/draft.dart';
import '../synthesis/finding_renderer.dart';
import 'pest_finding.dart';

/// Units used in bound values of pest claims.
const classIdUnit = 'class_id';
const countUnit = 'count';

/// How many possible pests an uncertain photo lists.
const pestMaxListedCandidates = 3;

/// The longest passage a pest answer quotes, in characters.
const pestMaxPassageLength = 280;

/// Words a pest result.
///
/// - A species the photo supports is a fact that cites the classifier's own
///   output, with a note that the score is a ranking and not a certainty.
/// - A group-level label stays a group label.
/// - An uncertain photo lists possibilities and does not name one pest.
/// - Written guidance quotes one passage and says where it came from.
/// - Anything missing is a limitation from the result's gaps.
class PestFindingRenderer implements FindingRenderer {
  const PestFindingRenderer();

  @override
  ValueType get type => pestFindingValueType;

  @override
  Set<OperationId> get operationIds => {
    pestIdentifyOperation,
    pestLookupOperation,
  };

  @override
  String get unavailableKey => 'pest.unavailable';

  @override
  List<Fragment> render(TaskResult result, RenderContext context) {
    final taskId = result.correlation.taskId;
    final finding = result.payload?.value;
    if (finding is! PestFinding) {
      return [
        Fragment(
          key: 'gap.unsupported_finding',
          kind: ClaimKind.limitation,
          taskId: taskId,
          args: {'task': taskId},
        ),
      ];
    }
    return [
      ..._photo(result, finding, context),
      ..._guidance(result, finding, context),
      for (final reason in result.gaps) _limitation(_gapKey(reason), taskId),
    ];
  }

  List<Fragment> _photo(
    TaskResult result,
    PestFinding finding,
    RenderContext context,
  ) {
    final model = _evidenceOf(result, EvidenceKind.model);
    if (model == null || finding.candidates.isEmpty) return const [];
    final taskId = result.correlation.taskId;
    final freshness = context.policy.assess(model, now: context.now);
    if (freshness == EvidenceFreshness.expired) {
      return [_limitation('pest.expired', taskId)];
    }
    final citation = _citation(model, freshness);
    BoundValue bound(String field, int value, String unit) => BoundValue(
      taskId: taskId,
      field: field,
      value: value,
      unit: unit,
      evidenceId: model.id,
      evidenceVersion: model.version,
    );

    final lead = finding.lead;
    final Fragment fact;
    if (lead != null) {
      fact = Fragment(
        key: lead.groupOnly ? 'pest.identified_group' : 'pest.identified',
        kind: ClaimKind.fact,
        taskId: taskId,
        args: {'name': lead.label},
        citations: [citation],
        values: [bound('classId', lead.id, classIdUnit)],
      );
    } else if (finding.status == PestStatus.uncertain) {
      final listed = finding.candidates.take(pestMaxListedCandidates).toList();
      fact = Fragment(
        key: 'pest.possibilities',
        kind: ClaimKind.fact,
        taskId: taskId,
        args: {'names': listed.map((c) => c.label).join(', ')},
        citations: [citation],
        values: [bound('listedCandidateCount', listed.length, countUnit)],
      );
    } else {
      return const [];
    }
    return [
      fact,
      Fragment(
        key: 'pest.not_probability',
        kind: ClaimKind.caveat,
        taskId: taskId,
        citations: [citation],
      ),
    ];
  }

  List<Fragment> _guidance(
    TaskResult result,
    PestFinding finding,
    RenderContext context,
  ) {
    final document = finding.evidence;
    final evidence = _evidenceOf(result, EvidenceKind.document);
    if (document == null || evidence == null || document.passages.isEmpty) {
      return const [];
    }
    final taskId = result.correlation.taskId;
    final freshness = context.policy.assess(evidence, now: context.now);
    if (freshness == EvidenceFreshness.expired) {
      return [_limitation('pest.expired', taskId)];
    }
    final citation = _citation(evidence, freshness);
    return [
      if (finding.status == PestStatus.guidance)
        Fragment(
          key: 'pest.guidance_intro',
          kind: ClaimKind.fact,
          taskId: taskId,
          args: {'name': document.label},
          citations: [citation],
        ),
      Fragment(
        key: 'pest.passage',
        kind: ClaimKind.fact,
        taskId: taskId,
        args: {'text': _shorten(document.passages.first.text)},
        citations: [citation],
      ),
      Fragment(
        key: 'pest.source',
        kind: ClaimKind.caveat,
        taskId: taskId,
        args: {'document': document.document, 'version': document.packVersion},
        citations: [citation],
      ),
    ];
  }

  String _gapKey(String reason) => switch (reason) {
    gapPestUncertain => 'pest.uncertain',
    gapPestNoCloseMatch => 'pest.no_match',
    gapPestEvidenceMissing => 'pest.evidence_missing',
    gapPestUnavailable => 'pest.unavailable',
    _ => 'gap.generic',
  };

  String _shorten(String text) {
    final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.length <= pestMaxPassageLength) return clean;
    final cut = clean.substring(0, pestMaxPassageLength);
    final space = cut.lastIndexOf(' ');
    return '${space > 0 ? cut.substring(0, space) : cut}…';
  }

  Fragment _limitation(String key, String taskId) =>
      Fragment(key: key, kind: ClaimKind.limitation, taskId: taskId);

  Citation _citation(EvidenceReference evidence, EvidenceFreshness freshness) =>
      Citation(
        evidenceId: evidence.id,
        evidenceVersion: evidence.version,
        shownAs: freshness,
        shownIssuedAt: freshness == EvidenceFreshness.unknown
            ? null
            : evidence.issuedAt,
      );

  EvidenceReference? _evidenceOf(TaskResult result, EvidenceKind kind) {
    for (final evidence in result.evidence) {
      if (evidence.kind == kind) return evidence;
    }
    return null;
  }
}
