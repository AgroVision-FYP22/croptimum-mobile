/// A cheap summary of a request, built without planning (methodology A5).
final class RequestProfile {
  /// Creates a validated profile.
  RequestProfile({
    required this.hasImage,
    required this.imageBytes,
    required Set<String> likelyOps,
    required Set<String> liveDataNeeds,
    required Set<String> cachedDataOps,
    required this.contextComplete,
    required this.localCoverage,
    required this.fastPathEligible,
    required this.historyRequested,
    required this.hasPoint,
  }) : likelyOps = Set.unmodifiable(likelyOps),
       liveDataNeeds = Set.unmodifiable(liveDataNeeds),
       cachedDataOps = Set.unmodifiable(cachedDataOps) {
    if (hasImage != imageBytes > 0) {
      throw ArgumentError('imageBytes must be positive exactly when hasImage');
    }
    if (!(localCoverage >= 0 && localCoverage <= 1)) {
      throw ArgumentError('localCoverage must be between 0 and 1');
    }
    if (!this.liveDataNeeds.containsAll(this.cachedDataOps)) {
      throw ArgumentError('cachedDataOps must be live-data needs');
    }
  }

  /// Whether a photo is attached.
  final bool hasImage;

  /// Size of the photo after compression, in bytes.
  final int imageBytes;

  /// Operations the request will probably trigger.
  final Set<String> likelyOps;

  /// Operations or data kinds that need current data, such as
  /// `weather.forecast`.
  final Set<String> liveDataNeeds;

  /// Live-data needs a ready local implementation can answer from cached data.
  final Set<String> cachedDataOps;

  /// Whether the context the likely operations need is known.
  final bool contextComplete;

  /// Share of [likelyOps] with a ready local implementation, from 0 to 1.
  final double localCoverage;

  /// Whether a deterministic path builds the plan, so no SLM call is needed.
  final bool fastPathEligible;

  /// Whether the request refers to earlier analyses.
  final bool historyRequested;

  /// Whether a field location is known and a likely operation would send it.
  final bool hasPoint;

  /// JSON form for the decision log. It holds no text and no coordinates.
  Map<String, Object?> toJson() => {
    'hasImage': hasImage,
    'imageBytes': imageBytes,
    'likelyOps': (likelyOps.toList()..sort()),
    'liveDataNeeds': (liveDataNeeds.toList()..sort()),
    'cachedDataOps': (cachedDataOps.toList()..sort()),
    'contextComplete': contextComplete,
    'localCoverage': localCoverage,
    'fastPathEligible': fastPathEligible,
    'historyRequested': historyRequested,
    'hasPoint': hasPoint,
  };
}
