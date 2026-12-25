import 'dart:convert';

/// What a question is about. It selects the table of the cost policy.
enum TopicKind {
  disease('D'),
  weather('W'),
  both('B');

  const TopicKind(this.key);

  /// The name in the settings file.
  final String key;
}

/// A step of a turn that is placed.
enum TurnStep {
  planner('P'),
  disease('D'),
  weather('W'),
  synthesizer('S'),
  judge('J');

  const TurnStep(this.key);

  /// The name in the settings file.
  final String key;
}

/// Where a step runs. [facts] is for the answer only: the checked facts,
/// written by fixed rules without a model.
enum StepPlace {
  phone('L'),
  cloud('C'),
  facts('T');

  const StepPlace(this.key);

  /// The name in the settings file.
  final String key;
}

/// A rate for easy questions and one for hard questions, from 0 to 1.
typedef EasyHard = ({double easy, double hard});

/// What was measured for one kind of question.
final class KindTable {
  const KindTable._({
    required this.cloudSeconds,
    required this.cloudTokens,
    required this.phoneSeconds,
    required this.success,
    required this.reports,
    required this.falseReports,
  });

  final Map<TurnStep, double> cloudSeconds;
  final Map<TurnStep, double> cloudTokens;
  final Map<TurnStep, double> phoneSeconds;

  /// How often a step does its job at a place.
  final Map<TurnStep, Map<StepPlace, EasyHard>> success;

  /// How often the phone says so when it could not do the job.
  final Map<TurnStep, EasyHard> reports;

  /// How often it says so although it did.
  final Map<TurnStep, EasyHard> falseReports;

  /// Disease, weather or both, in that order.
  Iterable<TurnStep> get specialists => const [
    TurnStep.disease,
    TurnStep.weather,
  ].where(cloudSeconds.containsKey);
}

/// The weights and tables of the cost policy, from `config/cost_policy.v1.json`.
///
/// The Python copy in `evaluation/placement_policy` reads the same file.
final class CostPolicyConfig {
  const CostPolicyConfig._({
    required this.version,
    required this.stepLossWeight,
    required this.tokenWeight,
    required this.answerLossWeight,
    required this.lateWeight,
    required this.hardShare,
    required this.signRecall,
    required this.signFalse,
    required this.judgeCatch,
    required this.repair,
    required this.cachedForecastShare,
    required this.coldSeconds,
    required this.factsSeconds,
    required this.phoneOverheadSeconds,
    required this.minFreeMemoryBytes,
    required this.minBatteryFraction,
    required this.kinds,
  });

  /// Decodes the settings file. Throws [FormatException] when a value is
  /// missing or out of range.
  factory CostPolicyConfig.parse(String source) {
    try {
      return _parse(jsonDecode(source) as Map<String, Object?>);
    } on TypeError {
      throw const FormatException(
        'A value of the cost policy has a wrong type',
      );
    }
  }

  static CostPolicyConfig _parse(Map<String, Object?> json) {
    final weights = _map(json, 'weights');
    final kinds = _map(json, 'kinds');
    final catches = _map(json, 'judge_catch');
    final version = json['version'];
    if (version is! String || version.isEmpty) {
      throw const FormatException('version is missing');
    }
    return CostPolicyConfig._(
      version: version,
      stepLossWeight: _number(weights, 'mu'),
      tokenWeight: _number(weights, 'lam'),
      answerLossWeight: _number(weights, 'nu'),
      lateWeight: _number(weights, 'kappa'),
      hardShare: _inner(json, 'hard_share'),
      signRecall: _inner(json, 'flag_recall'),
      signFalse: _inner(json, 'flag_false'),
      judgeCatch: {
        StepPlace.cloud: _rate(catches['C'], 'judge_catch.C'),
        StepPlace.phone: _rate(catches['L'], 'judge_catch.L'),
      },
      repair: _rate(json['repair_cloud'], 'repair_cloud'),
      cachedForecastShare: _rate(
        json['cached_forecast_share'],
        'cached_forecast_share',
      ),
      coldSeconds: _number(json, 'cold_s'),
      factsSeconds: _number(json, 'facts_s'),
      phoneOverheadSeconds: _number(json, 'phone_overhead_s'),
      minFreeMemoryBytes: (_number(json, 'min_free_memory_mb') * 1024 * 1024)
          .round(),
      minBatteryFraction: _number(json, 'min_battery_percent_above') / 100,
      kinds: {
        for (final kind in TopicKind.values)
          kind: _kind(_map(kinds, kind.key), kind),
      },
    );
  }

  final String version;

  /// The cost of a wrong plan or specialist result, in seconds.
  final double stepLossWeight;

  /// The cost of 1,000 cloud tokens, in seconds.
  final double tokenWeight;

  /// The cost of a bad answer text, in seconds.
  final double answerLossWeight;

  /// The extra cost of each second over 30.
  final double lateWeight;

  /// The share of hard questions, before the question is read.
  final double hardShare;

  /// How often a hard question shows a hard sign, and an easy one does.
  final double signRecall;
  final double signFalse;

  /// How often a Judge notices a planted mistake.
  final Map<StepPlace, double> judgeCatch;

  /// How often a noticed mistake is repaired.
  final double repair;
  final double cachedForecastShare;

  /// The time to load the prompt of one phone role.
  final double coldSeconds;
  final double factsSeconds;
  final double phoneOverheadSeconds;

  /// The phone model needs this much free memory, and more battery than this.
  final int minFreeMemoryBytes;
  final double minBatteryFraction;
  final Map<TopicKind, KindTable> kinds;

  static KindTable _kind(Map<String, Object?> json, TopicKind kind) {
    final steps = [
      TurnStep.planner,
      if (kind != TopicKind.weather) TurnStep.disease,
      if (kind != TopicKind.disease) TurnStep.weather,
      TurnStep.synthesizer,
      TurnStep.judge,
    ];
    final reporting = steps.take(steps.length - 2);
    Map<TurnStep, double> numbers(String key) {
      final values = _map(json, key);
      return {for (final step in steps) step: _number(values, step.key)};
    }

    Map<TurnStep, EasyHard> rates(String key) {
      final values = _map(json, key);
      return {
        for (final step in reporting)
          step: _pair(values[step.key], '$key.${step.key}'),
      };
    }

    final success = _map(json, 'q');
    return KindTable._(
      cloudSeconds: numbers('cloud_s'),
      cloudTokens: numbers('cloud_tokens'),
      phoneSeconds: numbers('phone_s'),
      success: {
        for (final step in steps)
          // The Judge is described by `judge_catch`.
          if (step != TurnStep.judge)
            step: {
              for (final place in StepPlace.values)
                if (place != StepPlace.facts || step == TurnStep.synthesizer)
                  place: _pair(
                    _map(success, step.key)[place.key],
                    'q.${step.key}.${place.key}',
                  ),
            },
      },
      reports: rates('reports'),
      falseReports: rates('reports_false'),
    );
  }

  static Map<String, Object?> _map(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! Map<String, Object?>) {
      throw FormatException('$key is missing');
    }
    return value;
  }

  static double _number(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! num || !value.isFinite || value < 0) {
      throw FormatException('$key must be a number that is not negative');
    }
    return value.toDouble();
  }

  static double _rate(Object? value, String key) {
    if (value is! num || !(value >= 0 && value <= 1)) {
      throw FormatException('$key must be between 0 and 1');
    }
    return value.toDouble();
  }

  /// A share that is divided by, so neither 0 nor 1.
  static double _inner(Map<String, Object?> json, String key) {
    final value = _rate(json[key], key);
    if (value == 0 || value == 1) {
      throw FormatException('$key must be above 0 and below 1');
    }
    return value;
  }

  static EasyHard _pair(Object? value, String key) {
    if (value is! List || value.length != 2) {
      throw FormatException('$key must have two rates');
    }
    return (easy: _rate(value[0], key), hard: _rate(value[1], key));
  }
}
