import '../common/instant.dart';
import 'evidence_reference.dart';

/// How much a piece of evidence can be relied on at a given moment.
enum Freshness {
  /// May be presented as applying now.
  current,

  /// Still usable, but must be shown with its date.
  dated,

  /// Its validity window has ended.
  expired,

  /// Its age or validity cannot be established, so it cannot support a claim
  /// about the present.
  unknown,
}

/// The one rule for freshness, shared by every component that needs it.
///
/// It never reads a clock: the caller passes the time, so results repeat.
final class FreshnessPolicy {
  const FreshnessPolicy({
    this.forecastMaxAge = const Duration(hours: 6),
    this.clockSkew = const Duration(minutes: 5),
  });

  /// How long after issue a forecast counts as current.
  final Duration forecastMaxAge;

  /// How far an issue time may be ahead of the phone's clock.
  final Duration clockSkew;

  Freshness assess(EvidenceReference evidence, {required Instant now}) {
    final issued = evidence.issuedAt;
    final until = evidence.validUntil;
    final ended = until != null && now.isAfter(until);

    // A guide past its review date is historical, not gone.
    if (evidence.kind == EvidenceKind.document) {
      if (until == null) return Freshness.unknown;
      return ended ? Freshness.dated : Freshness.current;
    }

    if (ended) return Freshness.expired;
    if (issued == null || issued.difference(now) > clockSkew) {
      return Freshness.unknown;
    }

    if (evidence.kind == EvidenceKind.forecast) {
      if (until == null) return Freshness.unknown;
      return now.difference(issued) > forecastMaxAge
          ? Freshness.dated
          : Freshness.current;
    }

    // Observations, model output and user statements are current only inside a
    // window that the source states.
    return until == null ? Freshness.dated : Freshness.current;
  }
}
