import '../tasks/soil.dart';
import '../tasks/weather.dart';
import 'disease_knowledge.dart' show PackInfo;

/// The soil knowledge pack: fertilizer schedules, crop pH ranges, the lime
/// table and searchable passages. Implemented in croptimum_knowledge.
///
/// Every method throws `PortException` when the pack can't be used.
abstract interface class SoilKnowledge {
  /// Pack identity, for evidence and logs.
  Future<PackInfo> packInfo();

  /// Crops whose name or alias equals [name] after normalising (NFC,
  /// lowercase, spaces collapsed). Empty when none does.
  Future<List<SoilCrop>> resolveCrop(String name);

  /// Every name and alias of every crop, normalised as for [resolveCrop], in
  /// name order. A name shared by two crops appears once for each.
  Future<List<SoilCropName>> cropNames();

  /// The fertilizer schedules published for a crop, in pack order.
  Future<List<FertilizerSchedule>> schedules(String cropId);

  /// The lime table, by pH then texture.
  Future<List<LimeRate>> limeRates();

  /// Passages that match [query], best first; at most [limit].
  Future<List<SoilPassage>> search(String query, {required int limit});
}

/// The soil map pack: about 1 km cells of the national soil database, with the
/// agro-ecological region of each. Implemented in croptimum_knowledge.
abstract interface class SoilMap {
  /// Pack identity, for evidence and logs.
  Future<PackInfo> packInfo();

  /// The cell that holds [location], or null when the map has no cell there
  /// (outside Sri Lanka, or the sea).
  Future<SoilCell?> cellAt(GeoLocation location);
}

/// Where a schedule, quote or map value comes from.
final class SoilSource {
  SoilSource({
    required this.sourceId,
    required this.title,
    required this.publisher,
    required this.url,
    required this.snapshotDate,
    required this.sha256,
  }) {
    if (sourceId.isEmpty) throw ArgumentError.value(sourceId, 'sourceId');
    if (snapshotDate != null && !snapshotDate!.isUtc) {
      throw ArgumentError.value(snapshotDate, 'snapshotDate', 'must be UTC');
    }
  }

  final String sourceId;
  final String title;
  final String publisher;
  final String url;

  /// The day the source was copied, or null when the pack does not know it.
  final DateTime? snapshotDate;
  final String sha256;
}

/// A name or alias the soil pack knows a crop by.
typedef SoilCropName = ({String name, String cropId});

/// A crop the soil pack knows.
final class SoilCrop {
  SoilCrop({required this.cropId, required this.displayName, this.phRange});

  final String cropId;
  final String displayName;

  /// The pH range the crop's page states, or null when it states none.
  final PhRange? phRange;
}

/// A crop's suitable pH range, read from a quote in its source page.
final class PhRange {
  PhRange({
    required this.minTenths,
    required this.maxTenths,
    required this.quote,
    required this.source,
  }) {
    if (minTenths > maxTenths) {
      throw ArgumentError('minTenths must not exceed maxTenths');
    }
  }

  final int minTenths;
  final int maxTenths;

  /// The words of the page that state the range.
  final String quote;
  final SoilSource source;
}

/// The fertilizers the schedules name.
enum Fertilizer { urea, tsp, mop, zincSulphate, kieserite }

/// The unit of a schedule's amounts.
enum ScheduleUnit {
  /// Kilograms per hectare.
  kgPerHectare,

  /// Grams per plant.
  gramsPerPlant,
}

/// When a schedule applies. A null field means the table does not depend on it.
final class ScheduleConditions {
  ScheduleConditions({
    Set<ClimaticZone>? zones,
    this.water,
    this.cropping,
    List<String>? districts,
    List<String>? excludedDistricts,
    this.growthHabit,
    this.varietyAgeTenthsMonths,
  }) : zones = zones == null ? null : Set.unmodifiable(zones),
       districts = districts == null ? null : List.unmodifiable(districts),
       excludedDistricts = excludedDistricts == null
           ? null
           : List.unmodifiable(excludedDistricts);

  final Set<ClimaticZone>? zones;
  final WaterRegime? water;
  final CroppingSystem? cropping;
  final List<String>? districts;
  final List<String>? excludedDistricts;
  final GrowthHabit? growthHabit;
  final int? varietyAgeTenthsMonths;
}

/// One fertilizer at one stage, as its table cell gives it.
final class FertilizerAmount {
  FertilizerAmount({
    required this.fertilizer,
    required this.amountTenths,
    required this.soilTestAdvised,
    required this.cellText,
  }) {
    final amount = amountTenths;
    if (amount != null && amount <= 0) {
      throw ArgumentError.value(amount, 'amountTenths', 'must be > 0');
    }
  }

  final Fertilizer fertilizer;

  /// Tenths of the schedule's unit, or null when the table marks it as not
  /// applied at this stage.
  final int? amountTenths;

  /// The table's footnote says to confirm this amount with a soil test.
  final bool soilTestAdvised;

  /// The cell as published.
  final String cellText;
}

/// One stage of a schedule, such as "Basal" or "Top dressing (2 weeks)".
final class FertilizerStage {
  FertilizerStage({
    required this.ordinal,
    required this.label,
    required List<FertilizerAmount> amounts,
  }) : amounts = List.unmodifiable(amounts);

  final int ordinal;

  /// The stage as the table names it.
  final String label;
  final List<FertilizerAmount> amounts;
}

/// One published fertilizer table for a crop.
final class FertilizerSchedule {
  FertilizerSchedule({
    required this.scheduleId,
    required this.label,
    required this.unit,
    required this.source,
    required this.locator,
    required this.conditions,
    required List<FertilizerStage> stages,
    this.note,
  }) : stages = List.unmodifiable(stages) {
    if (this.stages.isEmpty) throw ArgumentError('stages must not be empty');
  }

  final String scheduleId;

  /// What the table covers, such as "Wet zone, irrigated".
  final String label;
  final ScheduleUnit unit;
  final SoilSource source;

  /// Where in the source the table is.
  final String locator;
  final ScheduleConditions conditions;
  final List<FertilizerStage> stages;

  /// A caution the selection file records about the table, or null.
  final String? note;
}

/// One row of the lime table.
final class LimeRate {
  LimeRate({
    required this.phTenths,
    required this.texture,
    required this.kgPerHectare,
    required this.source,
  });

  final int phTenths;
  final LimeTexture texture;
  final int kgPerHectare;
  final SoilSource source;
}

/// A section of a soil knowledge-base page.
final class SoilPassage {
  SoilPassage({
    required this.passageId,
    required this.heading,
    required this.body,
    required this.sha256,
    required this.source,
  });

  final int passageId;
  final String heading;
  final String body;
  final String sha256;
  final SoilSource source;
}

/// Properties of the national soil database.
enum SoilProperty {
  /// pH in water, in hundredths.
  ph(100),

  /// Cation exchange capacity, in tenths of a cmol/kg.
  cec(10),

  /// Clay, in tenths of a percent.
  clay(10),

  /// Sand, in tenths of a percent.
  sand(10),

  /// Silt, in tenths of a percent.
  silt(10),

  /// Organic carbon, in tenths of a percent.
  organicCarbon(10),

  /// Bulk density, in hundredths of a g/cm3.
  bulkDensity(100),

  /// Water content at field capacity, in thousandths of a cm3/cm3.
  fieldCapacity(1000),

  /// Water content at wilting point, in thousandths of a cm3/cm3.
  wiltingPoint(1000);

  const SoilProperty(this.scale);

  /// Stored value = real value × scale.
  final int scale;
}

/// The five depths of the soil database, top first.
enum SoilDepth {
  cm0to5(0, 5),
  cm5to15(5, 15),
  cm15to30(15, 30),
  cm30to60(30, 60),
  cm60to100(60, 100);

  const SoilDepth(this.topCm, this.bottomCm);

  final int topCm;
  final int bottomCm;
}

/// An agro-ecological region.
final class AgroZone {
  AgroZone({
    required this.code,
    required this.climaticZone,
    required this.elevationBand,
    this.majorSoil,
    this.terrain,
    this.rainfallMm,
  });

  /// The region code, such as `WL3`.
  final String code;
  final ClimaticZone climaticZone;

  /// `low`, `mid` or `up` country.
  final String elevationBand;
  final String? majorSoil;
  final String? terrain;

  /// Mean annual rainfall the map states, in millimetres.
  final int? rainfallMm;
}

/// One map cell. Values are scaled integers ([SoilProperty.scale]); null means
/// the database has no value.
final class SoilCell {
  SoilCell({
    required this.cellId,
    required this.zone,
    required Map<SoilProperty, List<int?>> values,
    required this.source,
    required this.zoneSource,
  }) : values = Map.unmodifiable({
         for (final entry in values.entries)
           entry.key: List<int?>.unmodifiable(entry.value),
       }) {
    for (final entry in this.values.entries) {
      if (entry.value.length != SoilDepth.values.length) {
        throw ArgumentError('${entry.key.name} needs one value per depth');
      }
    }
  }

  final int cellId;

  /// The region holding the cell centre, or null at the coast's edge.
  final AgroZone? zone;
  final Map<SoilProperty, List<int?>> values;

  /// The soil database.
  final SoilSource source;

  /// The zone map.
  final SoilSource zoneSource;

  /// The stored value of [property] at [depth], or null.
  int? value(SoilProperty property, SoilDepth depth) =>
      values[property]?[depth.index];

  /// Whether the database has any soil value for this cell.
  bool get hasSoil =>
      values.values.any((depths) => depths.any((value) => value != null));
}
