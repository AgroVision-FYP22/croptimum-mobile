import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'soil_support.dart';

void main() {
  group('texture', () {
    TextureClass of(int clay, int sand, int silt) =>
        textureClass(clayTenths: clay, sandTenths: sand, siltTenths: silt);

    test('follows the texture triangle', () {
      expect(of(600, 200, 200), TextureClass.clay);
      expect(of(450, 100, 450), TextureClass.siltyClay);
      expect(of(450, 500, 50), TextureClass.sandyClay);
      expect(of(300, 300, 400), TextureClass.clayLoam);
      expect(of(300, 100, 600), TextureClass.siltyClayLoam);
      expect(of(313, 487, 200), TextureClass.sandyClayLoam);
      expect(of(200, 400, 400), TextureClass.loam);
      expect(of(150, 250, 600), TextureClass.siltLoam);
      expect(of(100, 650, 250), TextureClass.sandyLoam);
      expect(of(100, 750, 150), TextureClass.loamySand);
      expect(of(50, 100, 850), TextureClass.silt);
      expect(of(50, 920, 30), TextureClass.sand);
    });

    test('maps to the lime table columns where one fits', () {
      expect(limeTextureOf(TextureClass.loamySand), LimeTexture.sandyLoam);
      expect(limeTextureOf(TextureClass.siltLoam), LimeTexture.loam);
      expect(limeTextureOf(TextureClass.sandyClayLoam), LimeTexture.clayLoam);
      expect(limeTextureOf(TextureClass.clay), isNull);
      expect(limeTextureOf(TextureClass.sand), isNull);
    });
  });

  test('bands cut at their lower bound', () {
    expect(phBand(449), PhBand.extremelyAcidic);
    expect(phBand(450), PhBand.stronglyAcidic);
    expect(phBand(650), PhBand.nearNeutral);
    expect(phBand(800), PhBand.stronglyAlkaline);
    expect(organicCarbonLevel(14), Level.moderate);
    expect(organicCarbonLevel(25), Level.high);
    expect(cecLevel(49), Level.veryLow);
    expect(waterLevel(115), Level.moderate);
  });

  group('depth means', () {
    test('weigh each layer by its thickness', () {
      final cell = colomboCell();

      expect(topsoil(cell, SoilProperty.ph), 490);
      expect(topsoil(cell, SoilProperty.clay), 313);
      expect(topsoil(cell, SoilProperty.organicCarbon), 14);
      expect(availableWater(cell), 115);
    });

    test('leave out layers without a value, and are null without any', () {
      expect(weightedMean([null, 500, null], 2), 500);
      expect(weightedMean([null, null], 2), isNull);
      expect(topsoil(colomboCell(soil: false), SoilProperty.ph), isNull);
      expect(availableWater(colomboCell(soil: false)), isNull);
    });
  });

  test('a pH is compared with a range in tenths', () {
    final range = okra.phRange!;

    expect(phVerdict(599, range), PhVerdict.below);
    expect(phVerdict(600, range), PhVerdict.within);
    expect(phVerdict(680, range), PhVerdict.within);
    expect(phVerdict(681, range), PhVerdict.above);
  });

  group('schedule selection', () {
    test('an unknown fact rules nothing out, and names what differs', () {
      final pick = selectSchedules(paddySchedules);

      expect(pick.matches, hasLength(4));
      expect(pick.differing, {ScheduleDimension.zone, ScheduleDimension.water});
    });

    test('the zone from the map narrows it to the irrigation choice', () {
      final pick = selectSchedules(paddySchedules, zone: ClimaticZone.dry);

      expect(pick.matches.map((s) => s.scheduleId), [
        'paddy-izdz-irrigated',
        'paddy-izdz-rainfed',
      ]);
      expect(pick.differing, {ScheduleDimension.water});
    });

    test('what the farmer says wins over the map', () {
      final pick = selectSchedules(
        paddySchedules,
        zone: ClimaticZone.dry,
        conditions: FertilizerConditions(
          zone: ClimaticZone.wet,
          water: WaterRegime.rainfed,
        ),
      );

      expect(pick.matches.single.scheduleId, 'paddy-wet-rainfed');
      expect(pick.differing, isEmpty);
    });

    test('districts are matched without regard to case', () {
      FertilizerSchedule scheduleFor({
        List<String>? districts,
        List<String>? excluded,
      }) => FertilizerSchedule(
        scheduleId: 'x${districts ?? excluded}',
        label: 'x',
        unit: ScheduleUnit.kgPerHectare,
        source: paddySource,
        locator: 'x',
        conditions: ScheduleConditions(
          districts: districts,
          excludedDistricts: excluded,
        ),
        stages: okraSchedule.stages,
      );
      final upCountry = scheduleFor(districts: ['Nuwara Eliya', 'Badulla']);
      final elsewhere = scheduleFor(excluded: ['Nuwara Eliya', 'Badulla']);

      SelectedIds pick(String district) => selectSchedules([
        upCountry,
        elsewhere,
      ], conditions: FertilizerConditions(district: district)).matches;

      expect(pick('nuwara eliya'), [upCountry]);
      expect(pick('Kurunegala'), [elsewhere]);
      expect(selectSchedules([upCountry, elsewhere]).differing, {
        ScheduleDimension.district,
      });
    });
  });

  group('choice labels', () {
    test('plain labels when they already differ', () {
      expect(
        choiceLabels(paddySchedules, {
          ScheduleDimension.zone,
          ScheduleDimension.water,
        }),
        [
          'Paddy, wet, irrigated',
          'Paddy, wet, rainfed',
          'Paddy, intermediate/dry, irrigated',
          'Paddy, intermediate/dry, rainfed',
        ],
      );
    });

    test('adds what tells same-named tables apart', () {
      final tables = [
        for (final age in [30, 35, 40]) _aged('Dry, irrigated', age),
      ];

      expect(choiceLabels(tables, {ScheduleDimension.varietyAge}), [
        'Dry, irrigated, 3 month varieties',
        'Dry, irrigated, 3.5 month varieties',
        'Dry, irrigated, 4 month varieties',
      ]);
    });

    test('too many detailed labels fall back to each plain label once', () {
      final tables = [
        for (final label in [
          'Dry, irrigated',
          'Wet, irrigated',
          'Wet, rainfed',
        ])
          for (final age in [30, 35, 40]) _aged(label, age),
      ];

      expect(choiceLabels(tables, {ScheduleDimension.varietyAge}), [
        'Dry, irrigated',
        'Wet, irrigated',
        'Wet, rainfed',
      ]);
    });
  });

  group('lime rows', () {
    final table = limeTable();
    List<(int, LimeTexture)> rows(int ph, {LimeTexture? texture}) => [
      for (final r in limeRows(table, ph, texture: texture))
        (r.phTenths, r.texture),
    ];

    test('the row at the pH, one per texture', () {
      expect(rows(50).map((r) => r.$1).toSet(), {50});
      expect(rows(50), hasLength(3));
    });

    test('both neighbours when the pH is between rows, never a blend', () {
      expect(rows(52, texture: LimeTexture.loam), [
        (50, LimeTexture.loam),
        (55, LimeTexture.loam),
      ]);
    });

    test('the nearest end beyond the table', () {
      expect(rows(40, texture: LimeTexture.clayLoam), [
        (45, LimeTexture.clayLoam),
      ]);
      expect(rows(60, texture: LimeTexture.clayLoam), [
        (55, LimeTexture.clayLoam),
      ]);
    });

    test('nothing from an empty table', () {
      expect(limeRows(const [], 50), isEmpty);
    });
  });

  test('field totals scale a per-hectare amount by the area', () {
    final acre = FieldArea(amountTenths: 10, unit: AreaUnit.acre);
    final perches = FieldArea(amountTenths: 400, unit: AreaUnit.perch);

    expect(areaTenThousandthsHa(acre), 4047);
    expect(areaTenThousandthsHa(perches), 1012);
    // 65.0 kg/ha on one acre is 26.3 kg.
    expect(fieldTotalTenths(650, 4047), 263);
  });
}

typedef SelectedIds = List<FertilizerSchedule>;

FertilizerSchedule _aged(String label, int age) => FertilizerSchedule(
  scheduleId: '$label-$age',
  label: label,
  unit: ScheduleUnit.kgPerHectare,
  source: paddySource,
  locator: 'x',
  conditions: ScheduleConditions(varietyAgeTenthsMonths: age),
  stages: okraSchedule.stages,
);
