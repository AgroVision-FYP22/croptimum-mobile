import '../disease/disease_messages.dart';
import '../findings/findings_messages.dart';
import '../soil/soil_messages.dart';
import 'message_catalog.dart';

const englishCatalog = MessageCatalog(
  language: 'en',
  reviewed: true,
  messages: {
    'pest.identified': 'The photo most likely shows: {name}.',
    'pest.identified_group':
        'The photo most likely shows this group of pests: {name}.',
    'pest.possibilities': 'It could be one of: {names}.',
    'pest.not_probability':
        'This is a ranking from the photo, not a certainty.',
    'pest.guidance_intro': 'Guidance for {name}:',
    'pest.passage': '{text}',
    'pest.source': 'Source: {document}, version {version}.',
    'pest.uncertain': 'The photo does not clearly match one pest.',
    'pest.no_match': 'The photo does not closely match any pest we know.',
    'pest.evidence_missing': 'No written guidance was found for this pest.',
    'pest.unavailable': 'Pest identification is not available right now.',
    'pest.expired': 'The pest result has expired and is not used.',
    'weather.rain': 'Forecast rain for {date}: {rain} mm.',
    'weather.temperature': 'Expected temperature: {min} to {max} °C.',
    'weather.issued': 'Forecast issued {issued} (local time).',
    'weather.time_unknown': 'Forecast time is unknown.',
    'weather.grid_cell':
        'This is a forecast for the wider area, not for this exact field.',
    'weather.obs_temperature': 'Sensor {station}: temperature {value} °C.',
    'weather.obs_humidity': 'Sensor {station}: humidity {value}%.',
    'weather.obs_rain': 'Sensor {station}: rain in the last hour {value} mm.',
    'weather.obs_time': 'Sensor reading taken {time} (local time).',
    'weather.rain_missing': 'The rain amount was not reported.',
    'weather.temperature_missing': 'The temperature was not reported.',
    'weather.unavailable': 'Weather information is not available right now.',
    'weather.expired': 'The forecast has expired and is not used.',
    'weather.no_evidence':
        'The source of the forecast cannot be confirmed, so it is not shown.',
    'note.approximate_location': 'The place was taken from the town or district you named, so this is a forecast for that area, not for your field.',
    'note.approximate_area': 'The place was taken from the town or district you named, so this may not match your exact field.',
    'note.one_day_covered':
        'Only one day is covered. Ask about another day to see more.',
    'gap.generic': 'Some information could not be obtained.',
    'gap.unsupported_finding': 'A result for {task} cannot be shown yet.',
    'abstain.no_data':
        'There is not enough reliable information to answer this now.',
    'abstain.not_verified':
        'The answer could not be verified, so it is not shown.',
    'abstain.needs_input': 'More information is needed to answer this.',
    ...soilMessagesEn,
    ...diseaseMessagesEn,
    ...findingsMessagesEn,
  },
);
