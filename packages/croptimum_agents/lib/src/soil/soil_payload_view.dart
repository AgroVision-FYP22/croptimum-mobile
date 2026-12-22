import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../judge/payload_view.dart';
import 'soil_finding.dart';

/// Units of the numbers a soil answer binds.
const tenthsKgPerHa = 'tenths_kg_per_ha';
const tenthsGramsPerPlant = 'tenths_g_per_plant';
const tenthsKg = 'tenths_kg';
const hundredthsPh = 'hundredths_ph';
const tenthsPh = 'tenths_ph';
const tenthsPercent = 'tenths_percent';
const tenthsCmolPerKg = 'tenths_cmol_per_kg';
const thousandthsVolume = 'thousandths_cm3_per_cm3';
const millimetres = 'mm';
const kgPerHa = 'kg_per_ha';

/// Field names, shared by the renderer and the view so they cannot drift.
abstract final class SoilFields {
  /// A table amount; the suffix carries the schedule's unit.
  static String amount(int stage, Fertilizer f, ScheduleUnit unit) =>
      's$stage.${f.name}.${unit == ScheduleUnit.kgPerHectare ? 'ha' : 'plant'}';
  static String fieldTotal(int stage, Fertilizer f) =>
      's$stage.${f.name}.field';
  static String limeKg(int row) => 'lime.$row.kg';
  static String limePh(int row) => 'lime.$row.ph';
  static const sitePh = 'site.ph';
  static const siteOrganicCarbon = 'site.oc';
  static const siteClay = 'site.clay';
  static const siteSand = 'site.sand';
  static const siteCec = 'site.cec';
  static const siteWater = 'site.awc';
  static const siteRainfall = 'site.rainfall';
  static const cropPhMin = 'crop.phMin';
  static const cropPhMax = 'crop.phMax';
  static const testPh = 'test.ph';
}

final RegExp _amountField = RegExp(r'^s(\d+)\.([a-zA-Z]+)\.(ha|plant|field)$');
final RegExp _limeField = RegExp(r'^lime\.(\d+)\.(kg|ph)$');

/// How the Judge reads a [SoilFinding].
class SoilPayloadView implements PayloadView {
  const SoilPayloadView();

  @override
  bool handles(Object payload) => payload is SoilFinding;

  @override
  int? field(Object payload, String field) {
    final finding = payload as SoilFinding;
    final site = finding.site;
    final check = finding.phCheck;
    switch (field) {
      case SoilFields.sitePh:
        return site?.phHundredths;
      case SoilFields.siteOrganicCarbon:
        return site?.organicCarbonTenths;
      case SoilFields.siteClay:
        return site?.clayTenths;
      case SoilFields.siteSand:
        return site?.sandTenths;
      case SoilFields.siteCec:
        return site?.cecTenths;
      case SoilFields.siteWater:
        return site?.availableWaterThousandths;
      case SoilFields.siteRainfall:
        return site?.rainfallMm;
      case SoilFields.cropPhMin:
        return check?.minTenths;
      case SoilFields.cropPhMax:
        return check?.maxTenths;
      case SoilFields.testPh:
        return finding.testPhTenths;
    }
    final amount = _amountField.firstMatch(field);
    if (amount != null) {
      final plan = finding.plan;
      if (plan == null) return null;
      final index = int.parse(amount[1]!);
      final suffix = amount[3]!;
      final perHa = plan.unit == ScheduleUnit.kgPerHectare;
      if ((suffix == 'ha' && !perHa) || (suffix == 'plant' && perHa)) {
        return null;
      }
      if (index >= plan.stages.length) return null;
      for (final a in plan.stages[index].amounts) {
        if (a.fertilizer.name == amount[2]) {
          return suffix == 'field' ? a.fieldTotalTenths : a.amountTenths;
        }
      }
      return null;
    }
    final lime = _limeField.firstMatch(field);
    if (lime != null) {
      final index = int.parse(lime[1]!);
      if (index >= finding.lime.length) return null;
      final row = finding.lime[index];
      return lime[2] == 'kg' ? row.kgPerHectare : row.phTenths;
    }
    return null;
  }

  @override
  String? unit(String field) => switch (field) {
    SoilFields.sitePh => hundredthsPh,
    SoilFields.siteOrganicCarbon ||
    SoilFields.siteClay ||
    SoilFields.siteSand => tenthsPercent,
    SoilFields.siteCec => tenthsCmolPerKg,
    SoilFields.siteWater => thousandthsVolume,
    SoilFields.siteRainfall => millimetres,
    SoilFields.cropPhMin ||
    SoilFields.cropPhMax ||
    SoilFields.testPh => tenthsPh,
    _ when _limeField.firstMatch(field)?[2] == 'kg' => kgPerHa,
    _ when _limeField.hasMatch(field) => tenthsPh,
    _ => switch (_amountField.firstMatch(field)?[3]) {
      'ha' => tenthsKgPerHa,
      'plant' => tenthsGramsPerPlant,
      'field' => tenthsKg,
      _ => null,
    },
  };

  @override
  ({DateTime start, DateTime end})? window(Object payload) => null;
}
