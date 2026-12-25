import '../disease/disease_messages.dart';
import '../findings/findings_messages.dart';
import '../soil/soil_messages.dart';
import 'message_catalog.dart';

/// Tamil wording. DRAFT: a native speaker must review it before release.
const tamilCatalog = MessageCatalog(
  language: 'ta',
  reviewed: false,
  messages: {
    'pest.identified': 'புகைப்படத்தில் பெரும்பாலும் தெரிவது: {name}.',
    'pest.identified_group':
        'புகைப்படத்தில் பெரும்பாலும் தெரிவது இந்தப் பூச்சி குழு: {name}.',
    'pest.possibilities': 'இவற்றில் ஒன்றாக இருக்கலாம்: {names}.',
    'pest.not_probability':
        'இது புகைப்படத்தின் அடிப்படையிலான வரிசைப்படுத்தல் மட்டுமே, உறுதி அல்ல.',
    'pest.guidance_intro': '{name} பற்றிய வழிகாட்டுதல்:',
    'pest.passage': '{text}',
    'pest.source': 'மூலம்: {document}, பதிப்பு {version}.',
    'pest.uncertain': 'புகைப்படம் ஒரு பூச்சியுடன் தெளிவாகப் பொருந்தவில்லை.',
    'pest.no_match': 'புகைப்படம் நாங்கள் அறிந்த எந்தப் பூச்சியுடனும் நெருக்கமாகப் பொருந்தவில்லை.',
    'pest.evidence_missing':
        'இந்தப் பூச்சிக்கான எழுத்து வழிகாட்டுதல் கிடைக்கவில்லை.',
    'pest.unavailable': 'பூச்சி அடையாளம் காணுதல் இப்போது கிடைக்கவில்லை.',
    'pest.expired': 'பூச்சி முடிவு காலாவதியானதால் பயன்படுத்தப்படவில்லை.',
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
    'note.approximate_location': 'நீங்கள் குறிப்பிட்ட நகரம் அல்லது மாவட்டத்தின் அடிப்படையில் இடம் எடுக்கப்பட்டது; எனவே இது அந்தப் பகுதிக்கான முன்னறிவிப்பு, உங்கள் வயலுக்கானது அல்ல.',
    'note.approximate_area': 'நீங்கள் குறிப்பிட்ட நகரம் அல்லது மாவட்டத்தின் அடிப்படையில் இடம் எடுக்கப்பட்டது; எனவே இது உங்கள் வயலுக்கு சரியாகப் பொருந்தாமல் இருக்கலாம்.',
    'note.one_day_covered': 'ஒரு நாள் மட்டுமே உள்ளடக்கப்பட்டுள்ளது. மற்றொரு நாளைப் பற்றி கேளுங்கள்.',
    'gap.generic': 'சில தகவல்களைப் பெற முடியவில்லை.',
    'gap.unsupported_finding': '{task} க்கான முடிவை இன்னும் காட்ட முடியாது.',
    'abstain.no_data':
        'இதற்குப் பதிலளிக்கப் போதுமான நம்பகமான தகவல் இப்போது இல்லை.',
    'abstain.not_verified':
        'பதிலை உறுதிப்படுத்த முடியாததால் அது காட்டப்படவில்லை.',
    'abstain.needs_input': 'இதற்குப் பதிலளிக்கக் கூடுதல் தகவல் தேவை.',
    ...soilMessagesEn,
    ...diseaseMessagesEn,
    ...findingsMessagesEn,
  },
);
