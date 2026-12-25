import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../synthesis/draft.dart';
import '../synthesis/finding_renderer.dart';
import 'disease_finding.dart';
import 'disease_gaps.dart';
import 'disease_payload_view.dart';

/// Words a disease result.
///
/// - A disease the photo supports is a fact that cites the model's own output,
///   with a note that the score is a ranking and not a certainty.
/// - An uncertain photo lists possibilities and names no single disease.
/// - Guidance is quoted from the pack, and every source is named.
/// - Products come after farm practices, and their lines are never dropped.
/// - Anything missing is a limitation from the result's gaps.
class DiseaseFindingRenderer implements FindingRenderer {
  const DiseaseFindingRenderer();

  @override
  ValueType get type => diseaseFindingValueType;

  @override
  Set<OperationId> get operationIds => {
    diseaseIdentifyOperation,
    diseaseLookupOperation,
  };

  @override
  String get unavailableKey => 'disease.unavailable';

  @override
  List<Fragment> render(TaskOutcome result, RenderContext context) {
    final taskId = result.correlation.taskId;
    final finding = result.payload?.value;
    if (finding is! DiseaseFinding) {
      return [
        Fragment(
          key: 'gap.unsupported_finding',
          kind: ClaimKind.limitation,
          taskId: taskId,
          args: {'task': taskId},
        ),
      ];
    }
    final model = result.evidence
        .where((evidence) => evidence.kind == EvidenceKind.model)
        .firstOrNull;
    if (model != null &&
        context.policy.assess(model, now: context.now) == Freshness.expired) {
      // The guidance was chosen by the photo, so it goes as well.
      return [
        Fragment(
          key: 'disease.expired',
          kind: ClaimKind.limitation,
          taskId: taskId,
        ),
      ];
    }
    return [
      if (model != null) ..._photo(taskId, finding, _citation(model, context)),
      ..._guidance(result, finding, context),
      for (final gap in result.gaps) _limitation(gap, taskId, finding),
    ];
  }

  List<Fragment> _photo(
    String taskId,
    DiseaseFinding finding,
    Citation citation,
  ) {
    BoundValue bound(String field, int value, String unit) => BoundValue(
      taskId: taskId,
      field: field,
      value: value,
      unit: unit,
      evidenceId: citation.evidenceId,
      evidenceVersion: citation.evidenceVersion,
    );

    final listed = listedDiseaseNames(finding);
    final (String, Map<String, String>)? wording = switch (finding.outcome) {
      DiseaseOutcome.identified => (
        'disease.identified',
        {'name': finding.names.first.name},
      ),
      DiseaseOutcome.pestSuspected => (
        'disease.pest',
        {'name': finding.names.first.name},
      ),
      DiseaseOutcome.healthy => ('disease.healthy', {'crop': finding.crop}),
      DiseaseOutcome.possibilities => (
        'disease.possibilities',
        {'names': listed.join(', ')},
      ),
      _ => null,
    };
    if (wording == null) return const [];
    final (key, args) = wording;
    return [
      Fragment(
        key: key,
        kind: ClaimKind.fact,
        taskId: taskId,
        args: args,
        citations: [citation],
        values: [
          finding.outcome == DiseaseOutcome.possibilities
              ? bound(
                  'listedCandidateCount',
                  listed.length,
                  diseaseCandidateUnit,
                )
              : bound('accepted', 1, diseaseGateUnit),
        ],
      ),
      Fragment(
        key: 'disease.not_probability',
        kind: ClaimKind.caveat,
        taskId: taskId,
        citations: [citation],
      ),
    ];
  }

  List<Fragment> _guidance(
    TaskOutcome result,
    DiseaseFinding finding,
    RenderContext context,
  ) {
    final taskId = result.correlation.taskId;
    final citations = {
      for (final evidence in result.evidence)
        evidence.id: _citation(evidence, context),
    };
    final texts = [
      ?finding.difference,
      ...finding.passages,
    ].where((text) => citations.containsKey(text.evidenceId)).toList();
    final treatments = finding.treatments;
    final book = citations[treatments?.evidenceId];
    if (texts.isEmpty && book == null) return const [];

    final bySource = <(String, String), List<Citation>>{};
    for (final text in texts) {
      bySource
          .putIfAbsent((text.sourceTitle, text.sourceDate), () => [])
          .add(citations[text.evidenceId]!);
    }
    if (treatments != null && book != null) {
      bySource
          .putIfAbsent((
            treatments.sourceTitle,
            treatments.sourceDate,
          ), () => [])
          .add(book);
    }
    return [
      if (finding.outcome == DiseaseOutcome.guidance)
        Fragment(
          key: 'disease.guidance_intro',
          kind: ClaimKind.fact,
          taskId: taskId,
          args: {'name': finding.names.first.name},
          citations: [
            if (texts.isEmpty) book! else citations[texts.first.evidenceId]!,
          ],
        ),
      for (final (index, text) in texts.indexed)
        Fragment(
          key: 'disease.${text.section?.wireName ?? 'difference'}',
          kind: ClaimKind.fact,
          taskId: taskId,
          args: {'text': text.text},
          citations: [citations[text.evidenceId]!],
          // A long answer keeps the first, which answers the question best.
          // Products and their limits matter more than any of it.
          optional: index > 0 || book != null,
        ),
      if (treatments != null && book != null)
        ..._products(taskId, finding.names.first.name, treatments, book),
      for (final MapEntry(key: (title, date), value: cited) in bySource.entries)
        Fragment(
          key: 'disease.source',
          kind: ClaimKind.caveat,
          taskId: taskId,
          args: {'title': title, 'date': date},
          citations: cited,
        ),
    ];
  }

  List<Fragment> _products(
    String taskId,
    String name,
    DiseaseTreatments treatments,
    Citation book,
  ) {
    Fragment line(
      String key,
      Map<String, String> args, [
      ClaimKind kind = ClaimKind.fact,
    ]) => Fragment(
      key: key,
      kind: kind,
      taskId: taskId,
      args: args,
      citations: [book],
    );
    return [
      line(
        treatments.forVector ? 'disease.products_vector' : 'disease.products',
        {
          'name': name,
          'shown': '${treatments.lines.length}',
          'total': '${treatments.total}',
        },
      ),
      for (final text in treatments.lines)
        line('disease.product', {'text': text}),
      if (treatments.note case final note?)
        line('disease.product_note', {'text': note}, ClaimKind.caveat),
      line('disease.product_safety', const {}, ClaimKind.caveat),
    ];
  }

  Fragment _limitation(String gap, String taskId, DiseaseFinding finding) {
    final crop = {'crop': finding.crop};
    final (String key, Map<String, String> args) = switch (gap) {
      DiseaseGaps.lowConfidence =>
        finding.outcome == DiseaseOutcome.possibilities
            ? ('disease.uncertain', const {})
            : ('disease.no_match', crop),
      DiseaseGaps.pestSuspected => ('disease.pest_no_advice', const {}),
      DiseaseGaps.photoQualityLow => ('disease.photo_quality_low', const {}),
      DiseaseGaps.photoCheckMissing => ('disease.photo_not_checked', const {}),
      DiseaseGaps.photoNeeded => ('disease.photo_unusable', const {}),
      DiseaseGaps.uncalibratedScores => ('disease.uncalibrated', const {}),
      DiseaseGaps.unreviewedSource => ('disease.unreviewed', const {}),
      DiseaseGaps.guidanceMissing || DiseaseGaps.noGuidance => (
        // Saying that there is nothing would contradict the products above.
        finding.treatments == null
            ? 'disease.no_guidance'
            : 'disease.products_only',
        {'name': finding.names.first.name},
      ),
      DiseaseGaps.ambiguousTopic => (
        'disease.several_names',
        {'names': finding.names.map((name) => name.name).join(', ')},
      ),
      DiseaseGaps.unknownTopic => ('disease.name_not_found', crop),
      DiseaseGaps.cropNotCovered => ('disease.crop_not_covered', crop),
      DiseaseGaps.unsupportedCrop => ('disease.crop_no_photo', crop),
      DiseaseGaps.noTreatment => (
        'disease.no_treatment',
        {'name': finding.names.first.name},
      ),
      DiseaseGaps.treatmentNeedsDisease => (
        'disease.treatment_needs_disease',
        const {},
      ),
      _ => ('gap.generic', const {}),
    };
    return Fragment(
      key: key,
      kind: ClaimKind.limitation,
      taskId: taskId,
      args: args,
    );
  }

  Citation _citation(EvidenceReference evidence, RenderContext context) {
    final freshness = context.policy.assess(evidence, now: context.now);
    return Citation(
      evidenceId: evidence.id,
      evidenceVersion: evidence.version,
      shownAs: freshness,
      shownIssuedAt: freshness == Freshness.unknown ? null : evidence.issuedAt,
    );
  }
}
