import 'package:croptimum_contracts/croptimum_contracts.dart';

// Pure soil rules, ported from the cloud soil agent's interpretations.py. All
// values are scaled integers so that every number the answer shows can be
// compared exactly by the Judge.

/// USDA texture classes.
enum TextureClass {
  clay,
  siltyClay,
  sandyClay,
  clayLoam,
  siltyClayLoam,
  sandyClayLoam,
  loam,
  siltLoam,
  silt,
  sandyLoam,
  loamySand,
  sand,
}

/// The USDA texture triangle, from percentages in tenths. Follows the cloud
/// agent's `texture_class` branch for branch.
TextureClass textureClass({
  required int clayTenths,
  required int sandTenths,
  required int siltTenths,
}) {
  final clay = clayTenths, sand = sandTenths, silt = siltTenths;
  if (clay >= 400) {
    if (silt >= 400) return TextureClass.siltyClay;
    if (sand >= 450) return TextureClass.sandyClay;
    return TextureClass.clay;
  }
  if (clay >= 270) {
    if (sand >= 200 && sand <= 450) return TextureClass.clayLoam;
    if (sand < 200) return TextureClass.siltyClayLoam;
    return TextureClass.sandyClayLoam;
  }
  if (clay >= 70) {
    if (silt >= 500 && clay >= 120) return TextureClass.siltLoam;
    if (silt >= 500 && silt < 800) return TextureClass.siltLoam;
    if (silt >= 800) return TextureClass.silt;
    if (sand >= 520) {
      if (clay < 200) {
        return sand < 700 ? TextureClass.sandyLoam : TextureClass.loamySand;
      }
      return TextureClass.sandyClayLoam;
    }
    return TextureClass.loam;
  }
  if (silt >= 500) {
    return silt >= 800 ? TextureClass.silt : TextureClass.siltLoam;
  }
  if (sand >= 850) {
    return sand >= 900 ? TextureClass.sand : TextureClass.loamySand;
  }
  return sand >= 700 ? TextureClass.sandyLoam : TextureClass.loam;
}

/// The lime table's texture for a texture class, or null when the table has
/// no column for it (pure sand, silt or heavy clay).
LimeTexture? limeTextureOf(TextureClass texture) => switch (texture) {
  TextureClass.sandyLoam || TextureClass.loamySand => LimeTexture.sandyLoam,
  TextureClass.loam || TextureClass.siltLoam => LimeTexture.loam,
  TextureClass.clayLoam ||
  TextureClass.siltyClayLoam ||
  TextureClass.sandyClayLoam => LimeTexture.clayLoam,
  _ => null,
};

enum PhBand {
  extremelyAcidic,
  stronglyAcidic,
  moderatelyAcidic,
  slightlyAcidic,
  nearNeutral,
  slightlyAlkaline,
  moderatelyAlkaline,
  stronglyAlkaline,
}

/// pH bands of the cloud agent, from pH in hundredths.
PhBand phBand(int phHundredths) => switch (phHundredths) {
  < 450 => PhBand.extremelyAcidic,
  < 550 => PhBand.stronglyAcidic,
  < 600 => PhBand.moderatelyAcidic,
  < 650 => PhBand.slightlyAcidic,
  < 700 => PhBand.nearNeutral,
  < 750 => PhBand.slightlyAlkaline,
  < 800 => PhBand.moderatelyAlkaline,
  _ => PhBand.stronglyAlkaline,
};

/// Five levels used by the organic carbon, CEC and water bands.
enum Level { veryLow, low, moderate, good, high }

/// Organic carbon bands, from percent in tenths.
Level organicCarbonLevel(int tenths) => switch (tenths) {
  < 5 => Level.veryLow,
  < 10 => Level.low,
  < 15 => Level.moderate,
  < 25 => Level.good,
  _ => Level.high,
};

/// CEC bands, from cmol/kg in tenths.
Level cecLevel(int tenths) => switch (tenths) {
  < 50 => Level.veryLow,
  < 100 => Level.low,
  < 200 => Level.moderate,
  < 300 => Level.good,
  _ => Level.high,
};

/// Available water capacity bands, from cm3/cm3 in thousandths.
Level waterLevel(int thousandths) => switch (thousandths) {
  < 50 => Level.veryLow,
  < 100 => Level.low,
  < 150 => Level.moderate,
  < 200 => Level.good,
  _ => Level.high,
};

/// The depth-weighted mean of [values] over the first [depths] layers, rounded
/// half away from zero; layers without a value are left out. Null when none
/// has a value.
int? weightedMean(List<int?> values, int depths) {
  var sum = 0, weight = 0;
  for (var i = 0; i < depths && i < values.length; i++) {
    final value = values[i];
    if (value == null) continue;
    final layer = SoilDepth.values[i];
    final thickness = layer.bottomCm - layer.topCm;
    sum += value * thickness;
    weight += thickness;
  }
  if (weight == 0) return null;
  return (sum / weight).round();
}

/// Topsoil (0–15 cm) value of [property], in the map's own scale.
int? topsoil(SoilCell cell, SoilProperty property) =>
    weightedMean(cell.values[property] ?? const [], 2);

/// Available water capacity of the top 30 cm in thousandths of a cm3/cm3: the
/// weighted mean of field capacity minus wilting point.
int? availableWater(SoilCell cell) {
  final fc = cell.values[SoilProperty.fieldCapacity] ?? const [];
  final wp = cell.values[SoilProperty.wiltingPoint] ?? const [];
  return weightedMean([
    for (var i = 0; i < 3; i++)
      if (i < fc.length && i < wp.length && fc[i] != null && wp[i] != null)
        fc[i]! - wp[i]!
      else
        null,
  ], 3);
}

/// Where a pH sits against a crop's range.
enum PhVerdict { below, within, above }

/// Compares pH in hundredths with a range in tenths.
PhVerdict phVerdict(int phHundredths, PhRange range) {
  if (phHundredths < range.minTenths * 10) return PhVerdict.below;
  if (phHundredths > range.maxTenths * 10) return PhVerdict.above;
  return PhVerdict.within;
}

/// What tells two schedules of one crop apart.
enum ScheduleDimension {
  zone,
  water,
  cropping,
  district,
  growthHabit,
  varietyAge,
}

/// The schedules that fit what is known, and, when more than one does, what
/// would tell them apart.
typedef ScheduleSelection = ({
  List<FertilizerSchedule> matches,
  Set<ScheduleDimension> differing,
});

/// Keeps the schedules that do not contradict a known fact. A fact that is not
/// known rules nothing out.
ScheduleSelection selectSchedules(
  List<FertilizerSchedule> schedules, {
  ClimaticZone? zone,
  FertilizerConditions? conditions,
}) {
  final knownZone = conditions?.zone ?? zone;
  final district = conditions?.district?.trim().toLowerCase();
  bool fits(FertilizerSchedule schedule) {
    final c = schedule.conditions;
    if (knownZone != null && c.zones != null && !c.zones!.contains(knownZone)) {
      return false;
    }
    if (conditions?.water != null &&
        c.water != null &&
        c.water != conditions!.water) {
      return false;
    }
    if (conditions?.cropping != null &&
        c.cropping != null &&
        c.cropping != conditions!.cropping) {
      return false;
    }
    if (conditions?.growthHabit != null &&
        c.growthHabit != null &&
        c.growthHabit != conditions!.growthHabit) {
      return false;
    }
    if (conditions?.varietyAgeTenthsMonths != null &&
        c.varietyAgeTenthsMonths != null &&
        c.varietyAgeTenthsMonths != conditions!.varietyAgeTenthsMonths) {
      return false;
    }
    if (district != null) {
      final included = c.districts?.map((d) => d.toLowerCase());
      if (included != null && !included.contains(district)) return false;
      final excluded = c.excludedDistricts?.map((d) => d.toLowerCase());
      if (excluded != null && excluded.contains(district)) return false;
    }
    return true;
  }

  final matches = schedules.where(fits).toList();
  if (matches.length < 2) return (matches: matches, differing: const {});
  bool differs<T>(T Function(ScheduleConditions c) read) =>
      matches.map((s) => read(s.conditions)).toSet().length > 1;
  return (
    matches: matches,
    differing: {
      if (differs((c) => c.zones?.map((z) => z.index).join(',')))
        ScheduleDimension.zone,
      if (differs((c) => c.water)) ScheduleDimension.water,
      if (differs((c) => c.cropping)) ScheduleDimension.cropping,
      if (differs(
        (c) => '${c.districts?.join(',')}|${c.excludedDistricts?.join(',')}',
      ))
        ScheduleDimension.district,
      if (differs((c) => c.growthHabit)) ScheduleDimension.growthHabit,
      if (differs((c) => c.varietyAgeTenthsMonths))
        ScheduleDimension.varietyAge,
    },
  );
}

/// The lime table rows to show for a pH: the row at that pH, else the rows on
/// either side of it, else the nearest end of the table. No interpolation.
/// Rows are limited to [texture] when it is known.
List<LimeRate> limeRows(
  List<LimeRate> rates,
  int phTenths, {
  LimeTexture? texture,
}) {
  final usable = [
    for (final rate in rates)
      if (texture == null || rate.texture == texture) rate,
  ];
  if (usable.isEmpty) return const [];
  final levels = usable.map((r) => r.phTenths).toSet().toList()..sort();
  List<int> chosen;
  if (levels.contains(phTenths)) {
    chosen = [phTenths];
  } else if (phTenths < levels.first) {
    chosen = [levels.first];
  } else if (phTenths > levels.last) {
    chosen = [levels.last];
  } else {
    final upper = levels.firstWhere((level) => level > phTenths);
    final lower = levels.lastWhere((level) => level < phTenths);
    chosen = [lower, upper];
  }
  return [
    for (final rate in usable)
      if (chosen.contains(rate.phTenths)) rate,
  ];
}

/// Hectares in tenths of a [FieldArea]'s unit, as a field total multiplier in
/// ten-thousandths of a hectare.
int areaTenThousandthsHa(FieldArea area) => (area.hectares * 10000).round();

/// A per-hectare amount in tenths times an area in ten-thousandths of a
/// hectare: the field total in tenths of the amount's mass unit.
int fieldTotalTenths(int amountTenthsPerHa, int areaTenThousandthsHa) =>
    (amountTenthsPerHa * areaTenThousandthsHa / 10000).round();
