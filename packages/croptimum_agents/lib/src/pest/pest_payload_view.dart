import '../judge/payload_view.dart';
import 'pest_finding.dart';
import 'pest_renderer.dart';

/// How the Judge reads a [PestFinding].
class PestPayloadView implements PayloadView {
  const PestPayloadView();

  @override
  bool handles(Object payload) => payload is PestFinding;

  @override
  int? field(Object payload, String field) {
    final finding = payload as PestFinding;
    return switch (field) {
      'classId' => finding.lead?.id,
      'listedCandidateCount' =>
        finding.candidates.isEmpty
            ? null
            : finding.candidates.length < pestMaxListedCandidates
            ? finding.candidates.length
            : pestMaxListedCandidates,
      _ => null,
    };
  }

  @override
  String? unit(String field) => switch (field) {
    'classId' => classIdUnit,
    'listedCandidateCount' => countUnit,
    _ => null,
  };

  @override
  ({DateTime start, DateTime end})? window(Object payload) => null;
}
