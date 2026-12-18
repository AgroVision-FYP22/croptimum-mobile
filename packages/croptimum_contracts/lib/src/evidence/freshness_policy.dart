import 'evidence_reference.dart';

/// The one rule for how fresh a piece of evidence is, shared by the weather
/// worker, the Synthesizer and the Judge.
///
/// It never reads a clock: the caller passes the time, so results repeat.
class FreshnessPolicy {
  const FreshnessPolicy({
    this.forecastMaxAge = const Duration(hours: 6),
    this.clockSkew = const Duration(minutes: 5),
    this.adviceMaxAge = const Duration(hours: 24),
  });

  /// How long after issue a forecast counts as current.
  final Duration forecastMaxAge;

  /// How far an issue time may be ahead of the phone's clock.
  final Duration clockSkew;

  /// How long after issue evidence may still support advice to act.
  final Duration adviceMaxAge;

  EvidenceFreshness assess(
    EvidenceReference evidence, {
    required DateTime now,
  }) {
    final issued = evidence.issuedAt;
    final until = evidence.validUntil;
    final ended = until != null && now.isAfter(until);

    // A guide past its review date is historical, not gone.
    if (evidence.kind == EvidenceKind.document) {
      if (until == null) return EvidenceFreshness.unknown;
      return ended ? EvidenceFreshness.dated : EvidenceFreshness.current;
    }

    if (ended) return EvidenceFreshness.expired;
    if (issued == null || issued.difference(now) > clockSkew) {
      return EvidenceFreshness.unknown;
    }

    if (evidence.kind == EvidenceKind.forecast) {
      if (until == null) return EvidenceFreshness.unknown;
      return now.difference(issued) > forecastMaxAge
          ? EvidenceFreshness.dated
          : EvidenceFreshness.current;
    }

    // Observations, model output and user statements are current only inside a
    // window that the source states.
    return until == null ? EvidenceFreshness.dated : EvidenceFreshness.current;
  }

  /// Whether [evidence] is recent enough to base an action on, such as
  /// spraying or irrigating. It may still be reported as a dated fact when this
  /// is false.
  ///
  /// Unknown age never qualifies, and nor does a guide past its review date.
  bool supportsAdvice(EvidenceReference evidence, {required DateTime now}) {
    final freshness = assess(evidence, now: now);
    if (freshness == EvidenceFreshness.current) return true;
    if (freshness != EvidenceFreshness.dated) return false;
    final issued = evidence.issuedAt;
    return evidence.kind != EvidenceKind.document &&
        issued != null &&
        now.difference(issued) <= adviceMaxAge;
  }
}
