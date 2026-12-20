/// Why an implementation cannot run a task now (methodology A6.2).
enum GateCode {
  /// A cloud option in a Mobile turn.
  modeForbids('mode_forbids'),

  /// The Registry says it is not ready.
  notReady('not_ready'),

  /// A required model is not installed.
  modelMissing('model_missing'),

  /// A required knowledge pack is not installed.
  packMissing('pack_missing'),

  /// Not enough free memory.
  memory('memory'),

  /// The phone is too hot for model work.
  thermal('thermal'),

  /// The battery is critical and not charging.
  batteryCritical('battery_critical'),

  /// The evidence is too old and cached data is not allowed.
  staleEvidence('stale_evidence'),

  /// No Cloud Gateway is configured.
  gatewayNotConfigured('gateway_not_configured'),

  /// The link is not usable.
  linkDown('link_down'),

  /// The link is too slow.
  linkSlow('link_slow'),

  /// The link fails too often.
  linkUnreliable('link_unreliable'),

  /// The sharing policy forbids sending the data.
  privacy('privacy');

  const GateCode(this.wireName);

  /// Stable code used in JSON and logs.
  final String wireName;
}

/// One implementation removed by a gate.
final class GateRejection {
  /// Creates a rejection; [detail] is a short stable code such as
  /// `unknown_reading` or `above_limit`.
  GateRejection({
    required this.implId,
    required this.gate,
    required this.detail,
  }) {
    if (implId.isEmpty) throw ArgumentError('implId must not be empty');
    if (detail.isEmpty) throw ArgumentError('detail must not be empty');
  }

  /// Implementation rejected.
  final String implId;

  /// Gate that rejected it.
  final GateCode gate;

  /// Why, in a short stable form.
  final String detail;

  /// JSON form for the decision log.
  Map<String, Object?> toJson() => {
    'implId': implId,
    'gate': gate.wireName,
    'detail': detail,
  };
}
