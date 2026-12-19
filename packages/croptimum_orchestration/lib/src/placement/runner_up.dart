/// The next-best plan and how it differs. M13 fills it in.
final class RunnerUp {
  /// Creates a validated record.
  RunnerUp({required this.delta, required List<String> differsOn})
    : differsOn = List.unmodifiable(differsOn) {
    if (!delta.isFinite) throw ArgumentError('delta must be finite');
  }

  /// How much worse its objective is.
  final double delta;

  /// Tasks it places differently.
  final List<String> differsOn;

  /// JSON form for the decision log.
  Map<String, Object?> toJson() => {'delta': delta, 'differsOn': differsOn};
}
