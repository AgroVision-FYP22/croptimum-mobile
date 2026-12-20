import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'mode_config.dart';
import 'planning_capability.dart';
import 'request_facts.dart';
import 'request_profile.dart';

/// Builds a [RequestProfile] from keyword rules and the registry.
///
/// Pure: it reads the registry but changes nothing, and calls no model. The
/// lexicon is English only; Sinhala and Tamil terms are a later addition.
final class RequestProfileBuilder {
  /// Creates a builder that reads local readiness from [registry].
  RequestProfileBuilder({required this._registry, required this._config});

  static const String _identify = 'disease.identify';
  static const String _lookup = 'disease.lookup';
  static const String _weather = 'weather.forecast';

  /// Live data with no operation behind it yet, so no local implementation
  /// can ever supply it.
  static const String marketLiveNeed = 'market.price';

  static final RegExp _weatherTerms = RegExp(
    r'\b(weather|rain\w*|forecast\w*|temperature\w*)\b',
    caseSensitive: false,
  );
  static final RegExp _diseaseTerms = RegExp(
    r'\b(blight\w*|spot\w*|mildew\w*|wilt\w*|virus\w*|disease\w*|leaf|leaves)\b',
    caseSensitive: false,
  );
  static final RegExp _marketTerms = RegExp(
    r'\b(price\w*|market\w*)\b',
    caseSensitive: false,
  );

  final AgentRegistry _registry;
  final ModeConfig _config;

  /// Summarises [facts] given what the phone can do about [planning].
  RequestProfile build(RequestFacts facts, PlanningCapability planning) {
    final likelyOps = _likelyOps(facts);
    final liveNeeds = <String>{
      if (likelyOps.contains(_weather)) _weather,
      if (facts.structuredOp == null && _matchesMarket(facts.text))
        marketLiveNeed,
    };
    return RequestProfile(
      hasImage: facts.hasImage,
      imageBytes: facts.imageBytes,
      likelyOps: likelyOps,
      liveDataNeeds: liveNeeds,
      cachedDataOps: {
        for (final need in liveNeeds)
          if (_config.datedLiveDataOps.contains(need) && _hasLocal(need)) need,
      },
      contextComplete: _contextComplete(facts, likelyOps),
      localCoverage: _coverage(likelyOps),
      fastPathEligible: planning.fastPathEligible,
      historyRequested: facts.historyRequested,
      hasPoint: facts.hasPoint && likelyOps.any(_config.locationOps.contains),
    );
  }

  Set<String> _likelyOps(RequestFacts facts) {
    if (facts.structuredOp case final op?) return {op};
    final text = facts.text;
    return {
      if (facts.hasImage) _identify,
      if (text != null && _weatherTerms.hasMatch(text)) _weather,
      if (!facts.hasImage && text != null && _diseaseTerms.hasMatch(text))
        _lookup,
    };
  }

  bool _matchesMarket(String? text) =>
      text != null && _marketTerms.hasMatch(text);

  bool _hasLocal(String op) =>
      _registry.match(op, allowedSites: {ExecutionSite.local}).isNotEmpty;

  double _coverage(Set<String> ops) {
    if (ops.isEmpty) return 1;
    return ops.where(_hasLocal).length / ops.length;
  }

  bool _contextComplete(RequestFacts facts, Set<String> ops) {
    final needsCrop = ops.contains(_identify) || ops.contains(_lookup);
    if (needsCrop && facts.crop == null) return false;
    if (ops.contains(_weather) && !facts.hasPoint) return false;
    return true;
  }
}
