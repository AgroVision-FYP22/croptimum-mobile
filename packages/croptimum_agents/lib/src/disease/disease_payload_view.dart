import '../judge/payload_view.dart';
import 'disease_finding.dart';

/// Units used in bound values of disease claims.
const diseaseGateUnit = 'gate';
const diseaseCandidateUnit = 'count';

/// How many possible diseases an uncertain photo lists.
const diseaseMaxListedCandidates = 3;

/// The names an uncertain photo lists, best first and each once.
List<String> listedDiseaseNames(DiseaseFinding finding) =>
    {for (final name in finding.names) name.name}
        .take(diseaseMaxListedCandidates)
        .toList();

/// How the Judge reads a [DiseaseFinding].
///
/// `accepted` exists only when the photo supports one answer, so an answer that
/// names a disease for an undecided photo is rejected.
class DiseasePayloadView implements PayloadView {
  const DiseasePayloadView();

  @override
  bool handles(Object payload) => payload is DiseaseFinding;

  @override
  int? field(Object payload, String field) {
    final finding = payload as DiseaseFinding;
    return switch (field) {
      'accepted' => switch (finding.outcome) {
        DiseaseOutcome.identified ||
        DiseaseOutcome.healthy ||
        DiseaseOutcome.pestSuspected => 1,
        _ => null,
      },
      'listedCandidateCount'
          when finding.outcome == DiseaseOutcome.possibilities =>
        listedDiseaseNames(finding).length,
      _ => null,
    };
  }

  @override
  String? unit(String field) => switch (field) {
    'accepted' => diseaseGateUnit,
    'listedCandidateCount' => diseaseCandidateUnit,
    _ => null,
  };

  @override
  ({DateTime start, DateTime end})? window(Object payload) => null;
}
