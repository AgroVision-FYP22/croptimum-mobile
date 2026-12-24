import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/turn_inputs/area_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/conditions_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/input_reading.dart';
import 'package:croptimum_mobile/app/turn_inputs/pest_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/soil_test_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_soil_knowledge.dart';

/// Every rule of the message readers, as tables.
void main() {
  final crops = CropReader(testCropNames);

  /// Every value must come with words that are in the message.
  void checkSpans(String message, InputReading<Object> reading) {
    expect(reading.spans.isEmpty, reading.value == null, reason: message);
    for (final span in reading.spans) {
      expect(span.text, isNotEmpty);
      expect(message.substring(span.start, span.end), span.text);
    }
  }

  void table<T extends Object>(
    InputReading<T> Function(String) read,
    Map<String, T> cases,
  ) {
    cases.forEach((message, value) {
      test('"$message"', () {
        final reading = read(message);
        expect(reading.value, value, reason: '${reading.notes}');
        checkSpans(message, reading);
      });
    });
  }

  /// Messages that give no value. A null note means nothing was there to read.
  void refusals<T extends Object>(
    InputReading<T> Function(String) read,
    Map<String, ReaderNote?> cases,
  ) {
    cases.forEach((message, note) {
      test('"$message" gives none', () {
        final reading = read(message);
        expect(reading.value, isNull);
        expect(reading.spans, isEmpty);
        expect(reading.notes, note == null ? isEmpty : contains(note));
      });
    });
  }

  group('crop', () {
    table(crops.read, {
      'fertilizer for 2 acres of okra': 'okra',
      'urea for my PADDY field': 'paddy',
      'my brinjals are yellow': 'brinjal',
      'Tomatoes need water': 'tomato',
      'how much for long beans': 'long bean',
      'yard long  beans': 'yard-long bean',
      'lady’s fingers are small': "lady's finger",
      // Two names of one crop are one crop.
      'my paddy, I mean rice': 'paddy',
      // Rice land under another crop.
      'I grow beans in my paddy field': 'bean',
      'okra on paddy land': 'okra',
      // Other spellings give the pack's name.
      'fertilizer for brinjol': 'brinjal',
      'egg plants are small': 'brinjal',
      'urea for lady fingers': 'okra',
      'tomatoes, my tomatoe plants': 'tomato',
      'ela batu needs what': 'ela batu',
      'maize after paddy': 'maize',
      'urea two weeks after maize planting': 'maize',
      // Something made of a crop is not the crop.
      'can I put paddy straw on my tomato beds': 'tomato',
      "it's not paddy, it's maize": 'maize',
      'I have not fertilized my maize': 'maize',
      'I stopped growing paddy, now it is okra': 'okra',
      // Crops the pack does not list, so the agent can say so.
      'fertilizer for sweet potato': 'sweet potato',
      'winged beans': 'winged bean',
      'my turmeric is yellow': 'turmeric',
      'Leeks need water': 'leek',
      'urea for 5 year old coconut trees': 'coconut',
      'big onions or shallots': 'big onion',
      'grow ginger in my paddy field': 'ginger',
    });
    refusals(crops.read, {
      '': null,
      'how much urea per acre': null,
      'okra and chilli': ReaderNote.severalCrops,
      'okra or beans, which is better': ReaderNote.severalCrops,
      'beans and my paddy field': ReaderNote.severalCrops,
      'for my paddy land and okra': ReaderNote.severalCrops,
      'okra, rice field': ReaderNote.severalCrops,
      // A longer name holds the shorter one, and is a different crop.
      // Two crops, one of them outside the pack.
      'turmeric beside my paddy': ReaderNote.severalCrops,
      "I don't grow paddy": ReaderNote.cropRuledOut,
      'not paddy': ReaderNote.cropRuledOut,
      'what can I put after paddy': ReaderNote.cropRuledOut,
      'my paddy is yellow, not paddy': ReaderNote.cropRuledOut,
      'rice bran on the soil': null,
      // "til" is a crop in the pack and "until" in a message.
      'wait til tomorrow': null,
      'pricey licorice': null,
      // Words that are also something else.
      'how much lime does the soil need': null,
      'the leaves turned orange': null,
      'I use rubber boots and cotton gloves': null,
      'can I put coconut husks on the soil': null,
      'mustard oil on the leaves': null,
    });

    test('a name two crops share is not guessed between', () {
      final reader = CropReader(const [
        (name: 'gram', cropId: 'mung_bean'),
        (name: 'gram', cropId: 'black_gram'),
      ]);
      expect(reader.read('urea for gram').notes, {ReaderNote.severalCrops});
    });

    test('another name of a crop the pack lists gives the pack name', () {
      final reader = CropReader(const [(name: 'cassava', cropId: 'cassava')]);
      expect(reader.read('urea for manioc').value, 'cassava');
    });

    test('without names nothing is read', () {
      expect(CropReader(const []).read('okra').value, isNull);
    });
  });

  group('area', () {
    FieldArea area(int tenths, AreaUnit unit) =>
        FieldArea(amountTenths: tenths, unit: unit);

    table(readArea, {
      'for 2 acres of okra': area(20, AreaUnit.acre),
      '2.5 acres': area(25, AreaUnit.acre),
      '2ac of maize': area(20, AreaUnit.acre),
      'half an acre': area(5, AreaUnit.acre),
      'a half acre plot': area(5, AreaUnit.acre),
      '1/2 acre': area(5, AreaUnit.acre),
      '1 1/2 acres': area(15, AreaUnit.acre),
      '1½ acres': area(15, AreaUnit.acre),
      'one and a half acres': area(15, AreaUnit.acre),
      'I have an acre': area(10, AreaUnit.acre),
      'my 40 perch land': area(400, AreaUnit.perch),
      'twenty is wrong but ten perches': area(100, AreaUnit.perch),
      '1 ha of maize': area(10, AreaUnit.hectare),
      '1,000 square metres': area(10000, AreaUnit.squareMetre),
      '500 m2': area(5000, AreaUnit.squareMetre),
      'Is 50 kg urea enough for 1 acre of okra?': area(10, AreaUnit.acre),
      '100 kg per hectare on my 2 acres': area(20, AreaUnit.acre),
      // The same size said twice.
      'pH 5.2, 2 acres': area(20, AreaUnit.acre),
      '1 acre, that is 160 perches': area(10, AreaUnit.acre),
      // Exact in a smaller unit, so nothing is rounded.
      'a quarter acre': area(400, AreaUnit.perch),
      '3/4 acre': area(1200, AreaUnit.perch),
      '0.25 ha': area(25000, AreaUnit.squareMetre),
    });
    refusals(readArea, {
      'apply 50 kg urea': null,
      'top dressing after 2 weeks': null,
      'how much per acre': null,
      '50 kg an acre': null,
      '65 kg per 1 ha': null,
      'how much an acre': null,
      '2 plants': null,
      '5 acreage': null,
      '2 acres of okra and 1 acre of maize': ReaderNote.severalAreas,
      '1 acre 20 perches': ReaderNote.severalAreas,
      '2 to 3 acres': ReaderNote.areaUnclear,
      '2-3 acres': ReaderNote.areaUnclear,
      '2 acres or 3': ReaderNote.areaUnclear,
      '1,5 ha': ReaderNote.areaUnclear,
      'twenty five perches': ReaderNote.areaUnclear,
      'an acre and a half': ReaderNote.areaUnclear,
      'half of my 2 acres': ReaderNote.areaUnclear,
      '3 out of 10 acres': ReaderNote.areaUnclear,
      'less than 1 acre': ReaderNote.areaUnclear,
      'it is not 2 acres': ReaderNote.areaUnclear,
      'two fields of 1 acre each': ReaderNote.areaUnclear,
      '1/3 acre': ReaderNote.areaNotExact,
      '0 acres': ReaderNote.areaNotExact,
      '1/0 acre': ReaderNote.areaNotExact,
    });

    test('a size written in a smaller unit says so', () {
      expect(readArea('3/4 acre').notes, {ReaderNote.areaConverted});
      expect(readArea('2 acres').notes, isEmpty);
    });
  });

  group('conditions', () {
    table<FertilizerConditions>(readConditions, {
      'in the dry zone': FertilizerConditions(zone: ClimaticZone.dry),
      'wet-zone paddy': FertilizerConditions(zone: ClimaticZone.wet),
      'irrigated maize': FertilizerConditions(water: WaterRegime.irrigated),
      'urea on irrigated paddy': FertilizerConditions(
        water: WaterRegime.irrigated,
      ),
      'it is under irrigation': FertilizerConditions(
        water: WaterRegime.irrigated,
      ),
      'we get tank water': FertilizerConditions(water: WaterRegime.irrigated),
      'rain-fed field': FertilizerConditions(water: WaterRegime.rainfed),
      'it depends on rain': FertilizerConditions(water: WaterRegime.rainfed),
      'there is no irrigation': FertilizerConditions(
        water: WaterRegime.rainfed,
      ),
      'my land is not irrigated': FertilizerConditions(
        water: WaterRegime.rainfed,
      ),
      'without water supply': FertilizerConditions(water: WaterRegime.rainfed),
      "I don't irrigate my paddy": FertilizerConditions(
        water: WaterRegime.rainfed,
      ),
      'not rainfed, it is irrigated': FertilizerConditions(
        water: WaterRegime.irrigated,
      ),
      'upland field': FertilizerConditions(cropping: CroppingSystem.upland),
      'potato after paddy': FertilizerConditions(
        cropping: CroppingSystem.riceBased,
      ),
      'upland, not after paddy': FertilizerConditions(
        cropping: CroppingSystem.upland,
      ),
      'pole beans': FertilizerConditions(growthHabit: GrowthHabit.pole),
      'climbing variety': FertilizerConditions(growthHabit: GrowthHabit.pole),
      'bush beans': FertilizerConditions(growthHabit: GrowthHabit.bush),
      '3 month variety': FertilizerConditions(varietyAgeTenthsMonths: 30),
      '3½ month paddy variety': FertilizerConditions(
        varietyAgeTenthsMonths: 35,
      ),
      '3 1/2 months variety': FertilizerConditions(varietyAgeTenthsMonths: 35),
      'the variety takes 4 months': FertilizerConditions(
        varietyAgeTenthsMonths: 40,
      ),
      '105 day variety': FertilizerConditions(varietyAgeTenthsMonths: 35),
      'near Nuwara Eliya': FertilizerConditions(district: 'nuwara eliya'),
      'What will it be like in Galle?': FertilizerConditions(district: 'galle'),
      // A town stands for its district.
      'my field in Welimada': FertilizerConditions(district: 'badulla'),
      'Ella, Badulla': FertilizerConditions(district: 'badulla'),
      'I grow okra with the rain': FertilizerConditions(
        water: WaterRegime.rainfed,
      ),
      'we cultivate with the maha rains': FertilizerConditions(
        water: WaterRegime.rainfed,
      ),
      'we rely on rain water': FertilizerConditions(water: WaterRegime.rainfed),
      // One unclear fact does not take the others with it.
      'dry zone, irrigated or rainfed': FertilizerConditions(
        zone: ClimaticZone.dry,
      ),
    });
    refusals(readConditions, {
      '': null,
      'top dressing after 2 weeks': null,
      'my paddy is 3 months old': null,
      'the variety is 3 months old': null,
      'two weeks after paddy transplanting': null,
      'urea for my paddy field': null,
      'dry weather and wet soil': null,
      'dry and wet zone': ReaderNote.zoneUnclear,
      'not in the dry zone': ReaderNote.zoneUnclear,
      'how often should I irrigate': ReaderNote.waterUnclear,
      'Last year I irrigated, this year no water': ReaderNote.waterUnclear,
      "I used to irrigate but this season I can't irrigate":
          ReaderNote.waterUnclear,
      'I have irrigated land but I cannot irrigate now':
          ReaderNote.waterUnclear,
      'one field irrigated and one rainfed': ReaderNote.waterUnclear,
      'I have not fertilized my irrigated paddy': ReaderNote.waterUnclear,
      'it is not irrigated yet': ReaderNote.waterUnclear,
      'I irrigated yesterday': ReaderNote.waterUnclear,
      'should I use irrigated or not': ReaderNote.waterUnclear,
      'what if irrigated': ReaderNote.waterUnclear,
      '3 or 4 month variety': ReaderNote.varietyAgeUnclear,
      '60 day variety': ReaderNote.varietyAgeUnclear,
      '3 month variety or 4 month variety': ReaderNote.varietyAgeUnclear,
      'pole beans or bush beans': ReaderNote.growthHabitUnclear,
      'Colombo or Ampara': ReaderNote.severalDistricts,
    });

    test('a paddy field is rice land only under another crop', () {
      final reading = readConditions(
        'beans in my paddy field',
        cropIsNotRice: true,
      );
      expect(reading.value!.cropping, CroppingSystem.riceBased);
      expect(readConditions('beans in my paddy field').value, isNull);
    });

    test('days written as an age class say so', () {
      expect(readConditions('105 day variety').notes, {
        ReaderNote.varietyAgeFromDays,
      });
    });
  });

  group('soil test', () {
    table(readSoilTest, {
      'soil test shows pH 5.2': SoilTestValues(phTenths: 52),
      'ph is 5.2': SoilTestValues(phTenths: 52),
      'pH: 5.2': SoilTestValues(phTenths: 52),
      'PH=6': SoilTestValues(phTenths: 60),
      'a ph value of 5.20': SoilTestValues(phTenths: 52),
      'my soil is 5.2 pH': SoilTestValues(phTenths: 52),
      'pH 5.2 and 2 acres': SoilTestValues(phTenths: 52),
      'pH 5.2, target pH 6.5': SoilTestValues(phTenths: 52),
      'ph is 5.8, loam soil': SoilTestValues(
        phTenths: 58,
        texture: LimeTexture.loam,
      ),
      'sandy loam with pH 5': SoilTestValues(
        phTenths: 50,
        texture: LimeTexture.sandyLoam,
      ),
      // Another texture than the lime table's.
      'sandy clay loam, pH 5': SoilTestValues(phTenths: 50),
    });
    refusals(readSoilTest, {
      'what pH does okra need': null,
      'is my pH ok?': null,
      'phone 5.2': null,
      '5.2 kg of urea': null,
      'pH for 5 acres': null,
      'pH in 3 weeks': null,
      'raise the pH to 6.5': null,
      'ideal pH 6.5': null,
      'loam soil': null,
      'is a pH of 12 bad': ReaderNote.phOutOfRange,
      'pH 2.9': ReaderNote.phOutOfRange,
      'pH 5.2 or 5.8': ReaderNote.phUnclear,
      'pH 5.5-6.5': ReaderNote.phUnclear,
      'pH 5.2 here and pH 6.1 there': ReaderNote.phUnclear,
      'not pH 5.2': ReaderNote.phUnclear,
      'pH 5.25': ReaderNote.phNotExact,
    });
  });

  test('any mix of phrases gives only words of the message', () {
    // Random joins make messages no table thought of. The seed is fixed, so a
    // failure can be repeated.
    const pieces = [
      'okra', 'PADDY', 'sweet potato', 'long  beans', 'not', 'no', "don't", //
      'I', 'irrigated', 'irrigate', 'rain-fed', 'tank water', 'dry zone',
      'wet and dry zone', '2', '2.5', '1/2', '3½', '½', 'half an', 'one',
      'acre', 'acres', 'perches', 'ha', 'm²', 'kg', 'per', 'pH', 'ph is',
      '5.2', '12', '5.25', 'loam', 'clay loam', 'month variety', 'day variety',
      '105', 'upland', 'after paddy', 'bush beans', 'Badulla', 'හෙට', 'நாளை',
      'thrips', 'whiteflies', 'chilli thrips', 'in 3 days', 'this weekend',
      'next',
      'Friday',
      'tomorrow',
      'before',
      'İ',
      '🌾',
      '’',
      ',',
      '.',
      '?',
      '-',
      '/',
      'to',
      'or',
      'and',
      'my',
      'of',
    ];
    final random = Random(20261222);
    final dates = TurnDateReader();
    var values = 0;
    for (var i = 0; i < 20000; i++) {
      final message = [
        for (var n = 1 + random.nextInt(9); n > 0; n--)
          pieces[random.nextInt(pieces.length)],
      ].join(random.nextInt(8) == 0 ? '' : ' ');
      for (final reading in [
        crops.read(message),
        readArea(message),
        readConditions(message, cropIsNotRice: random.nextBool()),
        readSoilTest(message),
        readPestName(message),
      ]) {
        checkSpans(message, reading);
        if (reading.value != null) values++;
      }
      if (dates.read(message) case DateRead(:final words?)) {
        expect(message, contains(words));
        expect(words.trim(), isNotEmpty);
      }
    }
    expect(values, greaterThan(1000), reason: 'the mix must give values');
  });
}
