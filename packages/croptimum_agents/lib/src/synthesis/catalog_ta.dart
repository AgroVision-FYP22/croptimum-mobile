import 'message_catalog.dart';

/// Tamil wording. DRAFT: a native speaker must review it before release.
const tamilCatalog = MessageCatalog(
  language: 'ta',
  reviewed: false,
  messages: {
    'weather.rain': '{date} அன்று எதிர்பார்க்கப்படும் மழை: {rain} மி.மீ.',
    'weather.temperature':
        'எதிர்பார்க்கப்படும் வெப்பநிலை: {min} முதல் {max} °C வரை.',
    'weather.issued':
        'முன்னறிவிப்பு வெளியிடப்பட்ட நேரம்: {issued} (உள்ளூர் நேரம்).',
    'weather.time_unknown': 'முன்னறிவிப்பு வெளியிடப்பட்ட நேரம் தெரியவில்லை.',
    'weather.grid_cell': 'இது பரந்த பகுதிக்கான முன்னறிவிப்பு; உங்கள் வயலுக்கு சரியாகப் பொருந்தாமல் இருக்கலாம்.',
    'weather.obs_temperature': '{station} உணரி: வெப்பநிலை {value} °C.',
    'weather.obs_humidity': '{station} உணரி: ஈரப்பதம் {value}%.',
    'weather.obs_rain': '{station} உணரி: கடந்த ஒரு மணி நேர மழை {value} மி.மீ.',
    'weather.obs_time':
        'உணரி அளவீடு எடுக்கப்பட்ட நேரம்: {time} (உள்ளூர் நேரம்).',
    'weather.rain_missing': 'மழை அளவு பதிவாகவில்லை.',
    'weather.temperature_missing': 'வெப்பநிலை பதிவாகவில்லை.',
    'weather.unavailable': 'வானிலைத் தகவல் இப்போது கிடைக்கவில்லை.',
    'weather.expired': 'முன்னறிவிப்பு காலாவதியானதால் பயன்படுத்தப்படவில்லை.',
    'weather.no_evidence': 'முன்னறிவிப்பின் மூலத்தை உறுதிப்படுத்த முடியாததால் அது காட்டப்படவில்லை.',
    'gap.generic': 'சில தகவல்களைப் பெற முடியவில்லை.',
    'gap.unsupported_finding': '{task} க்கான முடிவை இன்னும் காட்ட முடியாது.',
    'abstain.no_data':
        'இதற்குப் பதிலளிக்கப் போதுமான நம்பகமான தகவல் இப்போது இல்லை.',
    'abstain.not_verified':
        'பதிலை உறுதிப்படுத்த முடியாததால் அது காட்டப்படவில்லை.',
    'abstain.needs_input': 'இதற்குப் பதிலளிக்கக் கூடுதல் தகவல் தேவை.',
  },
);
