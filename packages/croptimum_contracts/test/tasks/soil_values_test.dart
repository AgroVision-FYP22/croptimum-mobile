import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('FieldArea', () {
    test('converts to hectares', () {
      expect(FieldArea(amountTenths: 10, unit: AreaUnit.hectare).hectares, 1.0);
      expect(
        FieldArea(amountTenths: 10, unit: AreaUnit.acre).hectares,
        closeTo(0.4047, 1e-4),
      );
      expect(
        FieldArea(amountTenths: 1600, unit: AreaUnit.perch).hectares,
        closeTo(0.4047, 1e-4),
      );
    });

    test('round-trips and refuses a size of zero', () {
      final area = FieldArea(amountTenths: 25, unit: AreaUnit.acre);
      expect(FieldArea.fromCanonical(area.toCanonical()), area);
      expect(
        () => FieldArea(amountTenths: 0, unit: AreaUnit.acre),
        throwsArgumentError,
      );
    });
  });

  group('FertilizerConditions', () {
    test('leaves unknown facts out of the canonical form', () {
      final conditions = FertilizerConditions(water: WaterRegime.rainfed);
      expect(conditions.toCanonical(), {'water': 'rainfed'});
      expect(
        FertilizerConditions.fromCanonical(conditions.toCanonical()),
        conditions,
      );
    });

    test('round-trips every fact', () {
      final conditions = FertilizerConditions(
        zone: ClimaticZone.dry,
        water: WaterRegime.irrigated,
        cropping: CroppingSystem.riceBased,
        district: 'Badulla',
        growthHabit: GrowthHabit.pole,
        varietyAgeTenthsMonths: 35,
      );
      expect(
        FertilizerConditions.fromCanonical(conditions.toCanonical()),
        conditions,
      );
    });

    test('refuses a blank district and an impossible variety age', () {
      expect(() => FertilizerConditions(district: ' '), throwsArgumentError);
      expect(
        () => FertilizerConditions(varietyAgeTenthsMonths: 5),
        throwsArgumentError,
      );
    });
  });

  group('SoilTestValues', () {
    test('round-trips and checks the pH', () {
      final test = SoilTestValues(phTenths: 52, texture: LimeTexture.loam);
      expect(SoilTestValues.fromCanonical(test.toCanonical()), test);
      expect(() => SoilTestValues(phTenths: 2), throwsArgumentError);
      expect(() => SoilTestValues(phTenths: 141), throwsArgumentError);
    });
  });

  group('soil port values', () {
    final source = SoilSource(
      sourceId: 'kb:okra',
      title: 'Okra',
      publisher: 'DOA',
      url: 'https://doa.gov.lk/x/',
      snapshotDate: DateTime.utc(2026, 8, 27),
      sha256: 'a' * 64,
    );

    test('a not-applied amount is null, never zero', () {
      expect(
        FertilizerAmount(
          fertilizer: Fertilizer.urea,
          amountTenths: null,
          soilTestAdvised: false,
          cellText: '–',
        ).amountTenths,
        isNull,
      );
      expect(
        () => FertilizerAmount(
          fertilizer: Fertilizer.urea,
          amountTenths: 0,
          soilTestAdvised: false,
          cellText: '0',
        ),
        throwsArgumentError,
      );
    });

    test('a schedule needs stages, a pH range must be ordered', () {
      expect(
        () => FertilizerSchedule(
          scheduleId: 'okra',
          label: 'All',
          unit: ScheduleUnit.kgPerHectare,
          source: source,
          locator: 'x',
          conditions: ScheduleConditions(),
          stages: const [],
        ),
        throwsArgumentError,
      );
      expect(
        () => PhRange(minTenths: 70, maxTenths: 60, quote: 'q', source: source),
        throwsArgumentError,
      );
    });

    test('a cell needs one value per depth', () {
      expect(
        () => SoilCell(
          cellId: 1,
          zone: null,
          values: {
            SoilProperty.ph: [500],
          },
          source: source,
          zoneSource: source,
        ),
        throwsArgumentError,
      );
      final cell = SoilCell(
        cellId: 1,
        zone: null,
        values: {
          SoilProperty.ph: [500, null, null, null, null],
        },
        source: source,
        zoneSource: source,
      );
      expect(cell.value(SoilProperty.ph, SoilDepth.cm0to5), 500);
      expect(cell.value(SoilProperty.clay, SoilDepth.cm0to5), isNull);
      expect(cell.hasSoil, isTrue);
    });

    test('a snapshot date must be UTC', () {
      expect(
        () => SoilSource(
          sourceId: 's',
          title: 't',
          publisher: 'p',
          url: 'u',
          snapshotDate: DateTime(2026),
          sha256: 'a' * 64,
        ),
        throwsArgumentError,
      );
    });
  });
}
