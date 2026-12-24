import 'package:croptimum_agents/croptimum_agents.dart'
    show languageOf, weatherHorizonDays;

import 'turn_inputs/turn_date_reader.dart';
import 'turn_inputs/turn_inputs.dart';
import 'turn_inputs/turn_location.dart';

/// What the farmer is told when an answer needs more information, or the
/// turn could not run. Wording is fixed, in English, Sinhala and Tamil. The
/// Sinhala and Tamil text is a draft and needs review by a native speaker.
class AssistantText {
  const AssistantText._();

  /// The prompt for a missing input [slot], given why it is missing.
  static String clarification(
    String slot,
    String locale, {
    DateProblem? dateProblem,
    LocationProblem? locationProblem,
  }) {
    final language = languageOf(locale).language;
    final key = switch (slot) {
      turnSlotDate => switch (dateProblem) {
        DateProblem.past => 'date_past',
        DateProblem.tooFarAhead => 'date_far',
        DateProblem.ambiguous => 'date_ambiguous',
        _ => 'date_unreadable',
      },
      turnSlotLocation => switch (locationProblem) {
        LocationProblem.ambiguousPlace => 'place_ambiguous',
        LocationProblem.outsideArea => 'place_outside',
        _ => 'place_missing',
      },
      turnSlotPhoto => 'photo_missing',
      turnSlotCrop => 'crop_missing',
      turnSlotSoilTest => 'soil_test_missing',
      turnSlotPestName => 'pest_name_missing',
      _ => 'input_missing',
    };
    return _render(language, key);
  }

  /// Says that the question was not understood or is outside what the app
  /// does, and names the [topics] it can answer.
  static String notUnderstood(Iterable<String> topics, String locale) =>
      _withTopics('not_understood', topics, locale);

  /// Says which parts of the question this turn cannot answer. A choice without
  /// a `topic_` label here is shown by its Planner name.
  static String notCovered(Iterable<String> topics, String locale) =>
      _withTopics('not_covered', topics, locale);

  static String _withTopics(
    String key,
    Iterable<String> topics,
    String locale,
  ) {
    final language = languageOf(locale).language;
    return _render(language, key).replaceAll(
      '{topics}',
      topics
          .map((name) => _messages[language]!['topic_$name'] ?? name)
          .join('; '),
    );
  }

  static String couldNotStart(String locale) =>
      _render(languageOf(locale).language, 'could_not_start');

  static String _render(String language, String key) {
    final text = _messages[language]![key]!.replaceAll(
      '{days}',
      '$weatherHorizonDays',
    );
    return text;
  }

  static const _messages = <String, Map<String, String>>{
    'en': {
      'place_missing':
          'Where is the field? Name your district or town, or allow '
          'location access.',
      'place_ambiguous':
          'More than one place was named. Which one do you mean?',
      'place_outside':
          'That position is outside Sri Lanka. Name your district or town.',
      'date_unreadable':
          'The day could not be read. Say today, tomorrow, a day of the week '
          'or a date such as 20 Dec.',
      'date_past':
          'That day has already passed. Ask about today or a day '
          'to come.',
      'date_far':
          'A forecast covers only the next {days} days. Choose a nearer day.',
      'date_ambiguous': 'More than one day was named. Which day do you mean?',
      'photo_missing': 'Attach a photo to identify.',
      'crop_missing': 'Which crop is it? Name one crop.',
      'soil_test_missing':
          'What did the soil test show? Give the pH, for example pH 5.5.',
      'pest_name_missing':
          'Which pest is it? Name one pest, or attach a photo.',
      'input_missing': 'More information is needed to answer this.',
      'not_understood':
          'The question is not clear, or this app cannot answer it. You can '
          'ask about: {topics}.',
      'not_covered': 'This app cannot answer about this yet: {topics}.',
      'topic_weather': 'the weather',
      'topic_pest': 'pests',
      'topic_disease': 'plant diseases',
      'topic_soilfertilizer': 'fertilizer amounts',
      'topic_soilprofile': 'the soil type of a place',
      'topic_soiltest': 'soil tests',
      'topic_soilguidance': 'compost and soil care',
      'topic_price': 'market prices',
      'topic_support': 'subsidies, loans and insurance',
      'topic_growing': 'watering, varieties, planting and harvesting',
      'could_not_start': 'The question could not be started.',
    },
    'si': {
      'place_missing':
          'කුඹුර පිහිටා ඇත්තේ කොහේද? ඔබේ දිස්ත්‍රික්කය හෝ නගරය සඳහන් කරන්න, '
          'නැතහොත් ස්ථානය භාවිතයට ඉඩ දෙන්න.',
      'place_ambiguous': 'ස්ථාන එකකට වඩා සඳහන් කර ඇත. ඔබ අදහස් කරන්නේ කුමක්ද?',
      'place_outside': 'එම ස්ථානය ශ්‍රී ලංකාවෙන් පිටත ය. ඔබේ දිස්ත්‍රික්කය හෝ නගරය සඳහන් කරන්න.',
      'date_unreadable':
          'දිනය කියවිය නොහැකි විය. අද, හෙට, සතියේ දිනයක් හෝ 20 Dec වැනි දිනයක් '
          'කියන්න.',
      'date_past': 'ඒ දිනය දැනටමත් ගෙවී ඇත. අද හෝ ඉදිරි දිනයක් ගැන අසන්න.',
      'date_far':
          'අනාවැකිය ආවරණය කරන්නේ ඉදිරි දින {days} ක් පමණි. ළඟ දිනයක් තෝරන්න.',
      'date_ambiguous': 'දින එකකට වඩා සඳහන් කර ඇත. ඔබ අදහස් කරන්නේ කුමන දිනයද?',
      'photo_missing': 'හඳුනාගැනීමට ඡායාරූපයක් අමුණන්න.',
      'crop_missing': 'ඒ කුමන බෝගයද? එක් බෝගයක නම සඳහන් කරන්න.',
      'soil_test_missing':
          'පස් පරීක්ෂණයේ ප්‍රතිඵලය කුමක්ද? pH අගය සඳහන් කරන්න, උදා: pH 5.5.',
      'pest_name_missing':
          'ඒ කුමන පළිබෝධකයාද? එක් පළිබෝධකයෙකුගේ නම සඳහන් කරන්න, නැතහොත් '
          'ඡායාරූපයක් අමුණන්න.',
      'input_missing': 'මෙයට පිළිතුරු දීමට තවත් තොරතුරු අවශ්‍යයි.',
      'not_understood':
          'ප්‍රශ්නය පැහැදිලි නැත, නැතහොත් මෙම යෙදුමට එයට පිළිතුරු දිය නොහැක. '
          'ඔබට මේවා ගැන ඇසිය හැක: {topics}.',
      'not_covered': 'මෙම යෙදුමට තවම මේ ගැන පිළිතුරු දිය නොහැක: {topics}.',
      'topic_weather': 'කාලගුණය',
      'topic_pest': 'පළිබෝධ',
      'topic_disease': 'ශාක රෝග',
      'topic_soilfertilizer': 'පොහොර ප්‍රමාණ',
      'topic_soilprofile': 'ප්‍රදේශයක පස් වර්ගය',
      'topic_soiltest': 'පස් පරීක්ෂණ',
      'topic_soilguidance': 'කොම්පෝස්ට් සහ පස රැකගැනීම',
      'topic_price': 'වෙළඳපොළ මිල',
      'topic_support': 'සහනාධාර, ණය සහ රක්ෂණ',
      'topic_growing': 'ජලය දැමීම, ප්‍රභේද, වගා කිරීම සහ අස්වැන්න',
      'could_not_start': 'ප්‍රශ්නය ආරම්භ කළ නොහැකි විය.',
    },
    'ta': {
      'place_missing':
          'வயல் எங்கே உள்ளது? உங்கள் மாவட்டம் அல்லது நகரத்தைக் குறிப்பிடுங்கள், '
          'அல்லது இருப்பிட அணுகலை அனுமதியுங்கள்.',
      'place_ambiguous': 'ஒன்றுக்கு மேற்பட்ட இடங்கள் குறிப்பிடப்பட்டுள்ளன. எதைக் குறிக்கிறீர்கள்?',
      'place_outside':
          'அந்த இடம் இலங்கைக்கு வெளியே உள்ளது. உங்கள் மாவட்டம் அல்லது '
          'நகரத்தைக் குறிப்பிடுங்கள்.',
      'date_unreadable':
          'நாளைப் படிக்க முடியவில்லை. இன்று, நாளை, வாரத்தின் ஒரு நாள் அல்லது '
          '20 Dec போன்ற தேதியைச் சொல்லுங்கள்.',
      'date_past': 'அந்த நாள் ஏற்கனவே கடந்துவிட்டது. இன்று அல்லது வரும் நாளைப் பற்றிக் கேளுங்கள்.',
      'date_far': 'முன்னறிவிப்பு அடுத்த {days} நாட்களை மட்டுமே உள்ளடக்கும். அருகிலுள்ள நாளைத் தேர்ந்தெடுங்கள்.',
      'date_ambiguous': 'ஒன்றுக்கு மேற்பட்ட நாட்கள் குறிப்பிடப்பட்டுள்ளன. எந்த நாளைக் குறிக்கிறீர்கள்?',
      'photo_missing': 'அடையாளம் காண ஒரு புகைப்படத்தை இணையுங்கள்.',
      'crop_missing': 'அது எந்தப் பயிர்? ஒரு பயிரின் பெயரைக் குறிப்பிடுங்கள்.',
      'soil_test_missing': 'மண் பரிசோதனை என்ன காட்டியது? pH மதிப்பைக் குறிப்பிடுங்கள், உதாரணம்: pH 5.5.',
      'pest_name_missing':
          'அது எந்தப் பூச்சி? ஒரு பூச்சியின் பெயரைக் குறிப்பிடுங்கள், அல்லது '
          'ஒரு புகைப்படத்தை இணையுங்கள்.',
      'input_missing': 'இதற்குப் பதிலளிக்க மேலும் தகவல் தேவை.',
      'not_understood':
          'கேள்வி தெளிவாக இல்லை, அல்லது இந்தச் செயலியால் அதற்குப் பதிலளிக்க '
          'முடியாது. நீங்கள் இவற்றைப் பற்றிக் கேட்கலாம்: {topics}.',
      'not_covered':
          'இந்தச் செயலியால் இதைப் பற்றி இன்னும் பதிலளிக்க முடியாது: {topics}.',
      'topic_weather': 'வானிலை',
      'topic_pest': 'பூச்சிகள்',
      'topic_disease': 'தாவர நோய்கள்',
      'topic_soilfertilizer': 'உர அளவுகள்',
      'topic_soilprofile': 'ஒரு இடத்தின் மண் வகை',
      'topic_soiltest': 'மண் பரிசோதனை',
      'topic_soilguidance': 'கம்போஸ்ட் மற்றும் மண் பராமரிப்பு',
      'topic_price': 'சந்தை விலை',
      'topic_support': 'மானியம், கடன் மற்றும் காப்பீடு',
      'topic_growing': 'நீர்ப்பாசனம், ரகங்கள், நடவு மற்றும் அறுவடை',
      'could_not_start': 'கேள்வியைத் தொடங்க முடியவில்லை.',
    },
  };
}
