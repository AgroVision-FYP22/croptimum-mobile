import 'package:croptimum_contracts/croptimum_contracts.dart' show GeoLocation;

/// A district capital: the place a farmer's town or district name stands for
/// when no field position is known. Coordinates are approximate, to about a
/// kilometre, which is finer than a weather model grid.
class DistrictPlace {
  const DistrictPlace({
    required this.id,
    required this.english,
    required this.sinhala,
    required this.tamil,
    required this.latitude,
    required this.longitude,
  });

  final String id;

  /// Lower-case spellings in Latin letters.
  final List<String> english;

  /// Names as written in Sinhala and Tamil. They take case endings, so a
  /// longer word that starts with one still matches. These are drafts for a
  /// native speaker to review.
  final List<String> sinhala;
  final List<String> tamil;
  final double latitude;
  final double longitude;

  GeoLocation get location =>
      GeoLocation(latitude: latitude, longitude: longitude);
}

/// The 25 districts of Sri Lanka, by capital.
const sriLankaDistrictPlaces = <DistrictPlace>[
  DistrictPlace(
    id: 'colombo',
    english: ['colombo'],
    sinhala: ['කොළඹ'],
    tamil: ['கொழும்பு'],
    latitude: 6.9271,
    longitude: 79.8612,
  ),
  DistrictPlace(
    id: 'gampaha',
    english: ['gampaha'],
    sinhala: ['ගම්පහ'],
    tamil: ['கம்பஹா'],
    latitude: 7.0873,
    longitude: 79.9925,
  ),
  DistrictPlace(
    id: 'kalutara',
    english: ['kalutara'],
    sinhala: ['කළුතර'],
    tamil: ['களுத்துறை'],
    latitude: 6.5854,
    longitude: 79.9607,
  ),
  DistrictPlace(
    id: 'kandy',
    english: ['kandy'],
    sinhala: ['මහනුවර'],
    tamil: ['கண்டி'],
    latitude: 7.2906,
    longitude: 80.6337,
  ),
  DistrictPlace(
    id: 'matale',
    english: ['matale'],
    sinhala: ['මාතලේ'],
    tamil: ['மாத்தளை'],
    latitude: 7.4675,
    longitude: 80.6234,
  ),
  DistrictPlace(
    id: 'nuwara_eliya',
    english: ['nuwara eliya', 'nuwaraeliya'],
    sinhala: ['නුවරඑළිය', 'නුවර එළිය'],
    tamil: ['நுவரெலியா'],
    latitude: 6.9497,
    longitude: 80.7891,
  ),
  DistrictPlace(
    id: 'galle',
    english: ['galle'],
    sinhala: ['ගාල්ල'],
    tamil: ['காலி', 'காலியில்'],
    latitude: 6.0535,
    longitude: 80.2210,
  ),
  DistrictPlace(
    id: 'matara',
    english: ['matara'],
    sinhala: ['මාතර'],
    tamil: ['மாத்தறை'],
    latitude: 5.9549,
    longitude: 80.5550,
  ),
  DistrictPlace(
    id: 'hambantota',
    english: ['hambantota'],
    sinhala: ['හම්බන්තොට'],
    tamil: ['அம்பாந்தோட்டை'],
    latitude: 6.1241,
    longitude: 81.1185,
  ),
  DistrictPlace(
    id: 'jaffna',
    english: ['jaffna'],
    sinhala: ['යාපනය'],
    tamil: ['யாழ்ப்பாணம்'],
    latitude: 9.6615,
    longitude: 80.0255,
  ),
  DistrictPlace(
    id: 'kilinochchi',
    english: ['kilinochchi'],
    sinhala: ['කිලිනොච්චිය'],
    tamil: ['கிளிநொச்சி'],
    latitude: 9.3803,
    longitude: 80.3770,
  ),
  DistrictPlace(
    id: 'mannar',
    english: ['mannar'],
    sinhala: ['මන්නාරම'],
    tamil: ['மன்னார்'],
    latitude: 8.9810,
    longitude: 79.9044,
  ),
  DistrictPlace(
    id: 'vavuniya',
    english: ['vavuniya'],
    sinhala: ['වවුනියාව'],
    tamil: ['வவுனியா'],
    latitude: 8.7514,
    longitude: 80.4971,
  ),
  DistrictPlace(
    id: 'mullaitivu',
    english: ['mullaitivu'],
    sinhala: ['මුලතිව්'],
    tamil: ['முல்லைத்தீவு'],
    latitude: 9.2671,
    longitude: 80.8142,
  ),
  DistrictPlace(
    id: 'batticaloa',
    english: ['batticaloa'],
    sinhala: ['මඩකලපුව'],
    tamil: ['மட்டக்களப்பு'],
    latitude: 7.7102,
    longitude: 81.6924,
  ),
  DistrictPlace(
    id: 'ampara',
    english: ['ampara'],
    sinhala: ['අම්පාර'],
    tamil: ['அம்பாறை'],
    latitude: 7.2912,
    longitude: 81.6724,
  ),
  DistrictPlace(
    id: 'trincomalee',
    english: ['trincomalee', 'trinco'],
    sinhala: ['ත්‍රිකුණාමලය'],
    tamil: ['திருகோணமலை'],
    latitude: 8.5874,
    longitude: 81.2152,
  ),
  DistrictPlace(
    id: 'kurunegala',
    english: ['kurunegala'],
    sinhala: ['කුරුණෑගල'],
    tamil: ['குருணாகல்'],
    latitude: 7.4863,
    longitude: 80.3647,
  ),
  DistrictPlace(
    id: 'puttalam',
    english: ['puttalam'],
    sinhala: ['පුත්තලම'],
    tamil: ['புத்தளம்'],
    latitude: 8.0408,
    longitude: 79.8394,
  ),
  DistrictPlace(
    id: 'anuradhapura',
    english: ['anuradhapura'],
    sinhala: ['අනුරාධපුර'],
    tamil: ['அனுராதபுரம்'],
    latitude: 8.3114,
    longitude: 80.4037,
  ),
  DistrictPlace(
    id: 'polonnaruwa',
    english: ['polonnaruwa'],
    sinhala: ['පොළොන්නරුව'],
    tamil: ['பொலன்னறுவை'],
    latitude: 7.9403,
    longitude: 81.0188,
  ),
  DistrictPlace(
    id: 'badulla',
    english: ['badulla'],
    sinhala: ['බදුල්ල'],
    tamil: ['பதுளை'],
    latitude: 6.9934,
    longitude: 81.0550,
  ),
  DistrictPlace(
    id: 'monaragala',
    english: ['monaragala', 'moneragala'],
    sinhala: ['මොණරාගල'],
    tamil: ['மொனராகலை'],
    latitude: 6.8728,
    longitude: 81.3507,
  ),
  DistrictPlace(
    id: 'ratnapura',
    english: ['ratnapura'],
    sinhala: ['රත්නපුර'],
    tamil: ['இரத்தினபுரி'],
    latitude: 6.7056,
    longitude: 80.3847,
  ),
  DistrictPlace(
    id: 'kegalle',
    english: ['kegalle', 'kegalla'],
    sinhala: ['කෑගල්ල'],
    tamil: ['கேகாலை'],
    latitude: 7.2513,
    longitude: 80.3464,
  ),
];
