import 'message_catalog.dart';

/// Sinhala wording. DRAFT: a native speaker must review it before release.
const sinhalaCatalog = MessageCatalog(
  language: 'si',
  reviewed: false,
  messages: {
    'weather.rain': '{date} සඳහා වැසි අනාවැකිය: මි.මී. {rain}.',
    'weather.temperature': 'අපේක්ෂිත උෂ්ණත්වය: {min} සිට {max} °C දක්වා.',
    'weather.issued': 'අනාවැකිය නිකුත් කළේ {issued} (දේශීය වේලාව).',
    'weather.time_unknown': 'අනාවැකිය නිකුත් කළ වේලාව නොදනී.',
    'weather.grid_cell': 'මෙය පුළුල් ප්‍රදේශයක් සඳහා වන අනාවැකියකි, ඔබේ කුඹුරට නිශ්චිතව අදාළ නොවිය හැක.',
    'weather.obs_temperature': '{station} සංවේදකය: උෂ්ණත්වය {value} °C.',
    'weather.obs_humidity': '{station} සංවේදකය: ආර්ද්‍රතාවය {value}%.',
    'weather.obs_rain': '{station} සංවේදකය: පසුගිය පැයේ වැසි මි.මී. {value}.',
    'weather.obs_time': 'සංවේදක කියවීම ගත්තේ {time} (දේශීය වේලාව).',
    'weather.rain_missing': 'වැසි ප්‍රමාණය වාර්තා වී නැත.',
    'weather.temperature_missing': 'උෂ්ණත්වය වාර්තා වී නැත.',
    'weather.unavailable': 'කාලගුණ තොරතුරු දැන් ලබා ගත නොහැක.',
    'weather.expired': 'අනාවැකිය කල් ඉකුත් වී ඇති බැවින් භාවිත කර නැත.',
    'weather.no_evidence':
        'අනාවැකියේ මූලාශ්‍රය තහවුරු කළ නොහැකි බැවින් එය පෙන්වා නැත.',
    'gap.generic': 'සමහර තොරතුරු ලබා ගත නොහැකි විය.',
    'gap.unsupported_finding': '{task} සඳහා ප්‍රතිඵලයක් තවම පෙන්විය නොහැක.',
    'abstain.no_data': 'මෙයට පිළිතුරු දීමට තරම් විශ්වාසදායක තොරතුරු දැන් නැත.',
    'abstain.not_verified': 'පිළිතුර තහවුරු කළ නොහැකි වූ බැවින් එය පෙන්වා නැත.',
    'abstain.needs_input': 'මෙයට පිළිතුරු දීමට තවත් තොරතුරු අවශ්‍යයි.',
  },
);
