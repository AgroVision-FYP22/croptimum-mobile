import 'turn_router_config.dart';

/// A reason the phone is unlikely to answer a question fully.
enum HardSign {
  severalDays,
  severalPlaces,
  severalDiseases,
  symptomsWithoutPhoto,
  decision,
  calculation,
  followUp,
}

/// What kind of question it is. The names are the keys of the cost table.
enum QuestionKind {
  photo,
  namedDisease,
  weather,
  photoAndWeather,
  namedDiseaseAndWeather,
}

/// Reads the signs of a hard question with fixed patterns, and no model.
///
/// The patterns are English. A question in Sinhala or Tamil shows no signs
/// apart from its places.
final class QuestionSigns {
  const QuestionSigns(this._config);

  final TurnRouterConfig _config;

  /// The signs in [text]. An empty set means an easy question. [placeCount] is
  /// the number of different places the message names.
  Set<HardSign> read(
    String text, {
    required bool hasPhoto,
    required int placeCount,
  }) {
    final hard = _config.hardSigns;
    final diseases = _count(_config.diseases, text);
    final unnamed = !hasPhoto && diseases == 0;
    return {
      if (_count(_config.terms['dayWord']!, text) > 1 ||
          _any(hard['severalDays']!, text))
        HardSign.severalDays,
      if (placeCount > 1) HardSign.severalPlaces,
      if (diseases > 1 || _any(hard['severalDiseases']!, text))
        HardSign.severalDiseases,
      if (unnamed &&
          _any(_config.terms['plantPart']!, text) &&
          _any(_config.terms['symptom']!, text))
        HardSign.symptomsWithoutPhoto,
      if (_any(hard['decision']!, text)) HardSign.decision,
      if (_any(hard['calculation']!, text)) HardSign.calculation,
      if (unnamed && _any(hard['followUp']!, text)) HardSign.followUp,
    };
  }

  QuestionKind kind(String text, {required bool hasPhoto}) {
    final weather = _any(_config.terms['weather']!, text);
    if (hasPhoto) {
      return weather ? QuestionKind.photoAndWeather : QuestionKind.photo;
    }
    if (!weather) return QuestionKind.namedDisease;
    return _any(_config.diseases, text)
        ? QuestionKind.namedDiseaseAndWeather
        : QuestionKind.weather;
  }

  static bool _any(List<RegExp> patterns, String text) =>
      patterns.any((pattern) => pattern.hasMatch(text));

  static int _count(List<RegExp> patterns, String text) =>
      patterns.where((pattern) => pattern.hasMatch(text)).length;
}
