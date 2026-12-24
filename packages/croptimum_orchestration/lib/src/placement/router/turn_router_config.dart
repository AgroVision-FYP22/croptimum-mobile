import 'dart:convert';

/// Expected seconds on each side and cloud tokens for one kind of question.
typedef RouteCost = ({
  double phoneSeconds,
  double cloudSeconds,
  double cloudTokens,
});

/// Expected answer quality on each side, from 0 to 1.
typedef RouteQuality = ({double phone, double cloud});

/// The rules and numbers of the turn router, from `config/turn_router.v1.json`.
///
/// The replay tool in `evaluation/turn_router` reads the same file.
final class TurnRouterConfig {
  TurnRouterConfig._({
    required this.targetSeconds,
    required this.qualityWeight,
    required this.tokenWeight,
    required this.referenceTokens,
    required this.easy,
    required this.hard,
    required this.costs,
    required this.diseases,
    required this.terms,
    required this.hardSigns,
  });

  /// Decodes the settings file.
  factory TurnRouterConfig.parse(String source) {
    final json = jsonDecode(source) as Map<String, Object?>;
    if (json['version'] != 1) {
      throw FormatException('Unsupported version: ${json['version']}');
    }
    final quality = json['quality']! as Map<String, Object?>;
    final costs = Map.of(json['costs']! as Map<String, Object?>)
      ..remove('basis');
    final config = TurnRouterConfig._(
      targetSeconds: _number(json, 'targetSeconds'),
      qualityWeight: _number(json, 'qualityWeight'),
      tokenWeight: _number(json, 'tokenWeight'),
      referenceTokens: _number(json, 'referenceTokens'),
      easy: _quality(quality['easy']),
      hard: _quality(quality['hard']),
      costs: {
        for (final MapEntry(:key, :value) in costs.entries) key: _cost(value),
      },
      diseases: [
        for (final pattern
            in (json['diseases']! as Map<String, Object?>).values)
          RegExp(pattern! as String, caseSensitive: false),
      ],
      terms: _patterns(json['terms']),
      hardSigns: _patterns(json['hardSigns']),
    );
    if (config.targetSeconds == 0 || config.referenceTokens == 0) {
      throw const FormatException('The reference values must be above 0');
    }
    return config;
  }

  final double targetSeconds;
  final double qualityWeight;
  final double tokenWeight;
  final double referenceTokens;

  /// Quality when no hard sign is found.
  final RouteQuality easy;

  /// Quality when at least one hard sign is found.
  final RouteQuality hard;
  final Map<String, RouteCost> costs;
  final List<RegExp> diseases;
  final Map<String, List<RegExp>> terms;
  final Map<String, List<RegExp>> hardSigns;

  static double _number(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! num || !value.isFinite || value < 0) {
      throw FormatException('$key must be a number that is not negative');
    }
    return value.toDouble();
  }

  static RouteQuality _quality(Object? json) {
    final map = json! as Map<String, Object?>;
    final value = (phone: _number(map, 'phone'), cloud: _number(map, 'cloud'));
    if (value.phone > 1 || value.cloud > 1) {
      throw const FormatException('quality must be between 0 and 1');
    }
    return value;
  }

  static RouteCost _cost(Object? json) {
    final map = json! as Map<String, Object?>;
    return (
      phoneSeconds: _number(map, 'phoneSeconds'),
      cloudSeconds: _number(map, 'cloudSeconds'),
      cloudTokens: _number(map, 'cloudTokens'),
    );
  }

  static Map<String, List<RegExp>> _patterns(Object? json) => {
    for (final MapEntry(:key, :value)
        in (json! as Map<String, Object?>).entries)
      key: [
        for (final pattern in value! as List<Object?>)
          RegExp(pattern! as String, caseSensitive: false),
      ],
  };
}
