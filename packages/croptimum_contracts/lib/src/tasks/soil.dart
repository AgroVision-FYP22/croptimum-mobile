import '../agents/operation_spec.dart';

/// Value types of the soil operations' inputs. `Crop`, `Location` and
/// `Question` are the turn's own slots; the others wait for typed turn slots.
const cropValueType = ValueType('Crop');
const areaValueType = ValueType('Area');
const fertilizerConditionsValueType = ValueType('FertilizerConditions');
const soilTestValueType = ValueType('SoilTest');

/// Agro-climatic zones the Department of Agriculture tables are split by.
enum ClimaticZone { wet, intermediate, dry }

/// Whether a crop is irrigated or grown on rain.
enum WaterRegime { irrigated, rainfed }

/// Upland or rice-based cropping, as some vegetable tables split.
enum CroppingSystem { upland, riceBased }

/// Pole or bush growth, as the bean tables split.
enum GrowthHabit { pole, bush }

/// Units a farmer gives a field's size in.
enum AreaUnit {
  hectare(10000),
  acre(4046.8564224),
  // A Sri Lankan perch: 1/160 acre.
  perch(25.29285264),
  squareMetre(1);

  const AreaUnit(this.squareMetres);

  /// Square metres in one unit.
  final double squareMetres;
}

/// A field's size, as the farmer gave it.
final class FieldArea {
  /// [amountTenths] is the size in tenths of [unit] (`25` is 2.5 acres).
  FieldArea({required this.amountTenths, required this.unit}) {
    if (amountTenths <= 0) {
      throw ArgumentError.value(amountTenths, 'amountTenths', 'must be > 0');
    }
  }

  final int amountTenths;
  final AreaUnit unit;

  /// The size in hectares.
  double get hectares => amountTenths / 10 * unit.squareMetres / 10000;

  Map<String, Object?> toCanonical() => {
    'amountTenths': amountTenths,
    'unit': unit.name,
  };

  static FieldArea fromCanonical(Map<String, Object?> json) => FieldArea(
    amountTenths: json['amountTenths'] as int,
    unit: AreaUnit.values.byName(json['unit'] as String),
  );

  @override
  bool operator ==(Object other) =>
      other is FieldArea &&
      other.amountTenths == amountTenths &&
      other.unit == unit;

  @override
  int get hashCode => Object.hash(amountTenths, unit);
}

/// Facts that pick one fertilizer table among a crop's variants. Each is null
/// when the farmer has not said.
final class FertilizerConditions {
  FertilizerConditions({
    this.zone,
    this.water,
    this.cropping,
    this.district,
    this.growthHabit,
    this.varietyAgeTenthsMonths,
  }) {
    final district = this.district;
    if (district != null && district.trim().isEmpty) {
      throw ArgumentError.value(district, 'district', 'must not be blank');
    }
    final age = varietyAgeTenthsMonths;
    if (age != null && (age < 20 || age > 70)) {
      throw ArgumentError.value(age, 'varietyAgeTenthsMonths');
    }
  }

  final ClimaticZone? zone;
  final WaterRegime? water;
  final CroppingSystem? cropping;

  /// The district name, as written (for example `Badulla`).
  final String? district;
  final GrowthHabit? growthHabit;

  /// A paddy variety's age class in tenths of a month (`35` is 3.5 months).
  final int? varietyAgeTenthsMonths;

  Map<String, Object?> toCanonical() => {
    'zone': ?zone?.name,
    'water': ?water?.name,
    'cropping': ?cropping?.name,
    'district': ?district,
    'growthHabit': ?growthHabit?.name,
    'varietyAgeTenthsMonths': ?varietyAgeTenthsMonths,
  };

  static FertilizerConditions fromCanonical(Map<String, Object?> json) {
    T? named<T extends Enum>(List<T> values, String key) {
      final name = json[key] as String?;
      return name == null ? null : values.byName(name);
    }

    return FertilizerConditions(
      zone: named(ClimaticZone.values, 'zone'),
      water: named(WaterRegime.values, 'water'),
      cropping: named(CroppingSystem.values, 'cropping'),
      district: json['district'] as String?,
      growthHabit: named(GrowthHabit.values, 'growthHabit'),
      varietyAgeTenthsMonths: json['varietyAgeTenthsMonths'] as int?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FertilizerConditions &&
      other.zone == zone &&
      other.water == water &&
      other.cropping == cropping &&
      other.district == district &&
      other.growthHabit == growthHabit &&
      other.varietyAgeTenthsMonths == varietyAgeTenthsMonths;

  @override
  int get hashCode => Object.hash(
    zone,
    water,
    cropping,
    district,
    growthHabit,
    varietyAgeTenthsMonths,
  );
}

/// Soil textures the lime table distinguishes.
enum LimeTexture { sandyLoam, loam, clayLoam }

/// Results from the farmer's own soil test. Only pH is required.
final class SoilTestValues {
  SoilTestValues({required this.phTenths, this.texture}) {
    if (phTenths < 30 || phTenths > 100) {
      throw ArgumentError.value(phTenths, 'phTenths', 'must be 3.0 to 10.0');
    }
  }

  /// Soil pH in tenths (`52` is 5.2).
  final int phTenths;

  /// The texture, if the test or the farmer reports it.
  final LimeTexture? texture;

  Map<String, Object?> toCanonical() => {
    'phTenths': phTenths,
    'texture': ?texture?.name,
  };

  static SoilTestValues fromCanonical(Map<String, Object?> json) {
    final texture = json['texture'] as String?;
    return SoilTestValues(
      phTenths: json['phTenths'] as int,
      texture: texture == null ? null : LimeTexture.values.byName(texture),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SoilTestValues &&
      other.phTenths == phTenths &&
      other.texture == texture;

  @override
  int get hashCode => Object.hash(phTenths, texture);
}
