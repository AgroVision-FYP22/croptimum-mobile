import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../mode/execution_mode_resolver.dart';
import '../mode/planning_capability.dart';
import '../mode/request_profile.dart';
import 'question_signs.dart';
import 'turn_router_config.dart';

/// Where a question goes, and why.
final class RouteDecision {
  const RouteDecision({
    required this.site,
    required this.preferred,
    required this.signs,
    required this.kind,
    required this.phonePoints,
    required this.cloudPoints,
    required this.phoneBlockedBy,
    required this.cloudBlockedBy,
  });

  /// Null when neither side can answer; the blocking codes say why.
  final ExecutionSite? site;

  /// The side with fewer points, before the safety checks.
  final ExecutionSite preferred;
  final Set<HardSign> signs;
  final QuestionKind kind;
  final double phonePoints;
  final double cloudPoints;

  /// Reason codes of the Mode Resolver. Empty when the side can be used.
  final List<String> phoneBlockedBy;
  final List<String> cloudBlockedBy;

  /// Whether the cloud may be tried after the phone fails to answer.
  bool get cloudCanBackUp =>
      site == ExecutionSite.local && cloudBlockedBy.isEmpty;

  Map<String, Object?> toJson() => {
    'site': site?.name,
    'preferred': preferred.name,
    'signs': [for (final sign in signs) sign.name],
    'kind': kind.name,
    'phonePoints': phonePoints,
    'cloudPoints': cloudPoints,
    'phoneBlockedBy': phoneBlockedBy,
    'cloudBlockedBy': cloudBlockedBy,
  };
}

/// Chooses the phone or the cloud for a whole question, before planning.
///
/// Safety checks come first and are the Mode Resolver's own. When both sides
/// can answer, the one with fewer points is used:
///
/// `seconds / target + qualityWeight * (1 - quality)
///   + tokenWeight * cloudTokens / referenceTokens`
///
/// It makes no model call and does no I/O.
final class TurnRouter {
  TurnRouter(this._config, this._modes) : _signs = QuestionSigns(_config);

  final TurnRouterConfig _config;
  final ExecutionModeResolver _modes;
  final QuestionSigns _signs;

  RouteDecision route(
    String text, {
    required int placeCount,
    required PlacementSnapshot snapshot,
    required PlanningCapability planning,
    required SharingPolicy sharing,
    int imageBytes = 0,
    bool sendsLocation = false,
  }) {
    final hasPhoto = imageBytes > 0;
    final signs = _signs.read(text, hasPhoto: hasPhoto, placeCount: placeCount);
    final kind = _signs.kind(text, hasPhoto: hasPhoto);
    final cost = _config.costs[signs.isEmpty ? kind.name : 'hard']!;
    final quality = signs.isEmpty ? _config.easy : _config.hard;

    final phonePoints = _points(cost.phoneSeconds, quality.phone);
    final cloudPoints =
        _points(
          cost.cloudSeconds + _networkSeconds(snapshot, imageBytes),
          quality.cloud,
        ) +
        _config.tokenWeight * cost.cloudTokens / _config.referenceTokens;
    // A tie stays on the phone, as in methodology 6.3.
    final preferred = cloudPoints < phonePoints
        ? ExecutionSite.cloud
        : ExecutionSite.local;

    final profile = RequestProfile(
      hasImage: hasPhoto,
      imageBytes: imageBytes,
      likelyOps: const {},
      liveDataNeeds: const {},
      cachedDataOps: const {},
      contextComplete: true,
      localCoverage: 1,
      fastPathEligible: false,
      historyRequested: signs.contains(HardSign.followUp),
      hasPoint: sendsLocation,
    );
    List<String> blocked(ModePreference preference) {
      final decision = _modes.resolve(
        profile,
        UserExecutionSettings(preference: preference, sharingPolicy: sharing),
        snapshot,
        planning: planning,
      );
      return decision.mode == null ? decision.reasonCodes : const [];
    }

    final phoneBlockedBy = blocked(ModePreference.mobile);
    final cloudBlockedBy = blocked(ModePreference.cloud);
    final site = switch ((phoneBlockedBy.isEmpty, cloudBlockedBy.isEmpty)) {
      (true, true) => preferred,
      (true, false) => ExecutionSite.local,
      (false, true) => ExecutionSite.cloud,
      (false, false) => null,
    };
    return RouteDecision(
      site: site,
      preferred: preferred,
      signs: signs,
      kind: kind,
      phonePoints: phonePoints,
      cloudPoints: cloudPoints,
      phoneBlockedBy: phoneBlockedBy,
      cloudBlockedBy: cloudBlockedBy,
    );
  }

  double _points(double seconds, double quality) =>
      seconds / _config.targetSeconds + _config.qualityWeight * (1 - quality);

  /// Delay to the gateway and photo upload time, as far as they are known.
  static double _networkSeconds(PlacementSnapshot snapshot, int imageBytes) {
    final delay = (snapshot.rttMsEwma ?? 0) / 1000;
    final upload = snapshot.upKbpsEstimate;
    if (upload == null || upload <= 0) return delay;
    return delay + imageBytes * 8 / (upload * 1000);
  }
}
