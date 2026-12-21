import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

const soilFindingValueType = ValueType('SoilFinding');

const soilFertilizerOperation = OperationId('soil.fertilizer');
const soilProfileOperation = OperationId('soil.profile');
const soilTestOperation = OperationId('soil.test');
const soilGuidanceOperation = OperationId('soil.guidance');

/// How many schedule labels an ambiguous answer lists.
const soilMaxListedChoices = 6;

/// Gap reasons, so wording and Judge rules can match on them.
const gapSoilScheduleAmbiguous = 'soil.schedule_ambiguous';
const gapSoilNoSchedule = 'soil.no_schedule';
const gapSoilCropUnknown = 'soil.crop_unknown';
const gapSoilNoSoilValues = 'soil.no_soil_values';
const gapSoilNoCropRange = 'soil.no_crop_range';
const gapSoilAreaPerPlant = 'soil.area_per_plant';
const gapSoilUnavailable = 'soil.unavailable';

/// Evidence IDs inside one soil result. Passages use `P1` to `P3`.
const soilScheduleEvidenceId = 'E1';
const soilMapEvidenceId = 'E2';
const soilZoneEvidenceId = 'E3';
const soilCropPhEvidenceId = 'E4';
const soilLimeEvidenceId = 'E5';
const soilTestEvidenceId = 'E6';

enum SoilFindingKind { fertilizer, profile, test, guidance }

/// The source of one evidence ID, as the answer names it.
final class SourceNote {
  const SourceNote({
    required this.evidenceId,
    required this.title,
    this.snapshotDate,
  });

  final String evidenceId;
  final String title;

  /// `YYYY-MM-DD`, or null when the pack does not know when it was copied.
  final String? snapshotDate;

  Map<String, Object?> toCanonical() => {
    'evidenceId': evidenceId,
    'title': title,
    'snapshotDate': snapshotDate,
  };

  static SourceNote fromCanonical(Map<String, Object?> json) => SourceNote(
    evidenceId: json['evidenceId'] as String,
    title: json['title'] as String,
    snapshotDate: json['snapshotDate'] as String?,
  );
}

/// One fertilizer at one stage of the chosen schedule.
final class PlanAmount {
  const PlanAmount({
    required this.fertilizer,
    required this.amountTenths,
    required this.soilTestAdvised,
    this.fieldTotalTenths,
  });

  final Fertilizer fertilizer;

  /// Tenths of the schedule's unit, copied from the table; null when the table
  /// marks it as not applied.
  final int? amountTenths;
  final bool soilTestAdvised;

  /// The amount for the farmer's field, in tenths of a kilogram; derived, so
  /// the answer calls it approximate. Null without an area.
  final int? fieldTotalTenths;

  Map<String, Object?> toCanonical() => {
    'fertilizer': fertilizer.name,
    'amountTenths': amountTenths,
    'soilTestAdvised': soilTestAdvised,
    'fieldTotalTenths': fieldTotalTenths,
  };

  static PlanAmount fromCanonical(Map<String, Object?> json) => PlanAmount(
    fertilizer: Fertilizer.values.byName(json['fertilizer'] as String),
    amountTenths: json['amountTenths'] as int?,
    soilTestAdvised: json['soilTestAdvised'] as bool,
    fieldTotalTenths: json['fieldTotalTenths'] as int?,
  );
}

final class PlanStage {
  PlanStage({required this.label, required List<PlanAmount> amounts})
    : amounts = List.unmodifiable(amounts);

  final String label;
  final List<PlanAmount> amounts;

  Map<String, Object?> toCanonical() => {
    'label': label,
    'amounts': [for (final a in amounts) a.toCanonical()],
  };

  static PlanStage fromCanonical(Map<String, Object?> json) => PlanStage(
    label: json['label'] as String,
    amounts: [
      for (final a in json['amounts'] as List)
        PlanAmount.fromCanonical((a as Map).cast()),
    ],
  );
}

/// The one schedule that fits, copied from the pack.
final class FertilizerPlan {
  FertilizerPlan({
    required this.scheduleId,
    required this.label,
    required this.unit,
    required List<PlanStage> stages,
    this.note,
    this.areaTenThousandthsHa,
  }) : stages = List.unmodifiable(stages);

  final String scheduleId;
  final String label;
  final ScheduleUnit unit;
  final List<PlanStage> stages;
  final String? note;

  /// The farmer's field in ten-thousandths of a hectare, when given.
  final int? areaTenThousandthsHa;

  Map<String, Object?> toCanonical() => {
    'scheduleId': scheduleId,
    'label': label,
    'unit': unit.name,
    'stages': [for (final s in stages) s.toCanonical()],
    'note': note,
    'areaTenThousandthsHa': areaTenThousandthsHa,
  };

  static FertilizerPlan fromCanonical(Map<String, Object?> json) =>
      FertilizerPlan(
        scheduleId: json['scheduleId'] as String,
        label: json['label'] as String,
        unit: ScheduleUnit.values.byName(json['unit'] as String),
        stages: [
          for (final s in json['stages'] as List)
            PlanStage.fromCanonical((s as Map).cast()),
        ],
        note: json['note'] as String?,
        areaTenThousandthsHa: json['areaTenThousandthsHa'] as int?,
      );
}

/// What the soil map and zone map say about one place. Values keep the map's
/// scales: pH in hundredths, percentages and CEC in tenths, water in
/// thousandths.
final class SiteProfile {
  const SiteProfile({
    this.zoneCode,
    this.climaticZone,
    this.elevationBand,
    this.majorSoil,
    this.rainfallMm,
    this.phHundredths,
    this.organicCarbonTenths,
    this.clayTenths,
    this.sandTenths,
    this.siltTenths,
    this.cecTenths,
    this.availableWaterThousandths,
  });

  final String? zoneCode;
  final ClimaticZone? climaticZone;
  final String? elevationBand;
  final String? majorSoil;
  final int? rainfallMm;
  final int? phHundredths;
  final int? organicCarbonTenths;
  final int? clayTenths;
  final int? sandTenths;
  final int? siltTenths;
  final int? cecTenths;
  final int? availableWaterThousandths;

  bool get hasZone => zoneCode != null;
  bool get hasSoil => phHundredths != null || clayTenths != null;

  Map<String, Object?> toCanonical() => {
    'zoneCode': zoneCode,
    'climaticZone': climaticZone?.name,
    'elevationBand': elevationBand,
    'majorSoil': majorSoil,
    'rainfallMm': rainfallMm,
    'phHundredths': phHundredths,
    'organicCarbonTenths': organicCarbonTenths,
    'clayTenths': clayTenths,
    'sandTenths': sandTenths,
    'siltTenths': siltTenths,
    'cecTenths': cecTenths,
    'availableWaterThousandths': availableWaterThousandths,
  };

  static SiteProfile fromCanonical(Map<String, Object?> json) {
    final zone = json['climaticZone'] as String?;
    return SiteProfile(
      zoneCode: json['zoneCode'] as String?,
      climaticZone: zone == null ? null : ClimaticZone.values.byName(zone),
      elevationBand: json['elevationBand'] as String?,
      majorSoil: json['majorSoil'] as String?,
      rainfallMm: json['rainfallMm'] as int?,
      phHundredths: json['phHundredths'] as int?,
      organicCarbonTenths: json['organicCarbonTenths'] as int?,
      clayTenths: json['clayTenths'] as int?,
      sandTenths: json['sandTenths'] as int?,
      siltTenths: json['siltTenths'] as int?,
      cecTenths: json['cecTenths'] as int?,
      availableWaterThousandths: json['availableWaterThousandths'] as int?,
    );
  }
}

/// A crop's stated pH range, and the pH it is compared with.
final class PhCheck {
  const PhCheck({
    required this.minTenths,
    required this.maxTenths,
    required this.phHundredths,
  });

  final int minTenths;
  final int maxTenths;

  /// The pH compared: from the farmer's test or from the map.
  final int phHundredths;

  Map<String, Object?> toCanonical() => {
    'minTenths': minTenths,
    'maxTenths': maxTenths,
    'phHundredths': phHundredths,
  };

  static PhCheck fromCanonical(Map<String, Object?> json) => PhCheck(
    minTenths: json['minTenths'] as int,
    maxTenths: json['maxTenths'] as int,
    phHundredths: json['phHundredths'] as int,
  );
}

final class LimeRow {
  const LimeRow({
    required this.phTenths,
    required this.texture,
    required this.kgPerHectare,
  });

  final int phTenths;
  final LimeTexture texture;
  final int kgPerHectare;

  Map<String, Object?> toCanonical() => {
    'phTenths': phTenths,
    'texture': texture.name,
    'kgPerHectare': kgPerHectare,
  };

  static LimeRow fromCanonical(Map<String, Object?> json) => LimeRow(
    phTenths: json['phTenths'] as int,
    texture: LimeTexture.values.byName(json['texture'] as String),
    kgPerHectare: json['kgPerHectare'] as int,
  );
}

final class PassageQuote {
  const PassageQuote({
    required this.passageId,
    required this.evidenceId,
    required this.heading,
    required this.text,
  });

  final int passageId;
  final String evidenceId;
  final String heading;

  /// The passage, shortened to what the answer quotes.
  final String text;

  Map<String, Object?> toCanonical() => {
    'passageId': passageId,
    'evidenceId': evidenceId,
    'heading': heading,
    'text': text,
  };

  static PassageQuote fromCanonical(Map<String, Object?> json) => PassageQuote(
    passageId: json['passageId'] as int,
    evidenceId: json['evidenceId'] as String,
    heading: json['heading'] as String,
    text: json['text'] as String,
  );
}

/// What a soil operation found, in the shape the workflow stores. Only the
/// parts its operation fills are set.
final class SoilFinding {
  SoilFinding({
    required this.kind,
    this.cropName,
    this.plan,
    List<String> choices = const [],
    List<ScheduleNeed> needs = const [],
    this.site,
    this.phCheck,
    this.testPhTenths,
    this.limeTexture,
    List<LimeRow> lime = const [],
    List<PassageQuote> passages = const [],
    List<SourceNote> sources = const [],
  }) : choices = List.unmodifiable(choices),
       needs = List.unmodifiable(needs),
       lime = List.unmodifiable(lime),
       passages = List.unmodifiable(passages),
       sources = List.unmodifiable(sources);

  final SoilFindingKind kind;
  final String? cropName;
  final FertilizerPlan? plan;

  /// Labels of the schedules that fit, when more than one does.
  final List<String> choices;

  /// What would pick one of [choices].
  final List<ScheduleNeed> needs;
  final SiteProfile? site;
  final PhCheck? phCheck;

  /// The pH the farmer's test reported.
  final int? testPhTenths;

  /// The texture the lime rows were chosen for, or null for all.
  final LimeTexture? limeTexture;
  final List<LimeRow> lime;
  final List<PassageQuote> passages;
  final List<SourceNote> sources;

  SourceNote? sourceOf(String evidenceId) {
    for (final source in sources) {
      if (source.evidenceId == evidenceId) return source;
    }
    return null;
  }

  Map<String, Object?> toCanonical() => {
    'kind': kind.name,
    'cropName': cropName,
    'plan': plan?.toCanonical(),
    'choices': choices,
    'needs': [for (final n in needs) n.name],
    'site': site?.toCanonical(),
    'phCheck': phCheck?.toCanonical(),
    'testPhTenths': testPhTenths,
    'limeTexture': limeTexture?.name,
    'lime': [for (final l in lime) l.toCanonical()],
    'passages': [for (final p in passages) p.toCanonical()],
    'sources': [for (final s in sources) s.toCanonical()],
  };

  static SoilFinding fromCanonical(Map<String, Object?> json) {
    Map<String, Object?>? object(String key) =>
        (json[key] as Map?)?.cast<String, Object?>();
    List<Map<String, Object?>> objects(String key) => [
      for (final item in json[key] as List) (item as Map).cast(),
    ];
    final plan = object('plan');
    final site = object('site');
    final check = object('phCheck');
    final texture = json['limeTexture'] as String?;
    return SoilFinding(
      kind: SoilFindingKind.values.byName(json['kind'] as String),
      cropName: json['cropName'] as String?,
      plan: plan == null ? null : FertilizerPlan.fromCanonical(plan),
      choices: [for (final c in json['choices'] as List) c as String],
      needs: [
        for (final n in json['needs'] as List)
          ScheduleNeed.values.byName(n as String),
      ],
      site: site == null ? null : SiteProfile.fromCanonical(site),
      phCheck: check == null ? null : PhCheck.fromCanonical(check),
      testPhTenths: json['testPhTenths'] as int?,
      limeTexture: texture == null ? null : LimeTexture.values.byName(texture),
      lime: objects('lime').map(LimeRow.fromCanonical).toList(),
      passages: objects('passages').map(PassageQuote.fromCanonical).toList(),
      sources: objects('sources').map(SourceNote.fromCanonical).toList(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SoilFinding &&
      jsonEncode(other.toCanonical()) == jsonEncode(toCanonical());

  @override
  int get hashCode => jsonEncode(toCanonical()).hashCode;
}

/// What the farmer could say to pick one schedule. Mirrors the rules'
/// `ScheduleDimension`, kept here so the payload does not depend on them.
enum ScheduleNeed { zone, water, cropping, district, growthHabit, varietyAge }

/// Stores a [SoilFinding] in the durable Blackboard.
class SoilFindingCodec implements ValueCodec {
  const SoilFindingCodec();

  @override
  ValueType get type => soilFindingValueType;

  @override
  Object? encode(Object value) {
    if (value is! SoilFinding) throw ArgumentError('Expected a SoilFinding.');
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) =>
      SoilFinding.fromCanonical((json as Map).cast<String, Object?>());
}

/// Stores the typed soil inputs. Nothing fills them yet; they are ready for
/// typed turn slots.
class FieldAreaCodec implements ValueCodec {
  const FieldAreaCodec();

  @override
  ValueType get type => areaValueType;

  @override
  Object? encode(Object value) {
    if (value is! FieldArea) throw ArgumentError('Expected a FieldArea.');
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) =>
      FieldArea.fromCanonical((json as Map).cast<String, Object?>());
}

class FertilizerConditionsCodec implements ValueCodec {
  const FertilizerConditionsCodec();

  @override
  ValueType get type => fertilizerConditionsValueType;

  @override
  Object? encode(Object value) {
    if (value is! FertilizerConditions) {
      throw ArgumentError('Expected FertilizerConditions.');
    }
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) =>
      FertilizerConditions.fromCanonical((json as Map).cast<String, Object?>());
}

class SoilTestCodec implements ValueCodec {
  const SoilTestCodec();

  @override
  ValueType get type => soilTestValueType;

  @override
  Object? encode(Object value) {
    if (value is! SoilTestValues) {
      throw ArgumentError('Expected SoilTestValues.');
    }
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) =>
      SoilTestValues.fromCanonical((json as Map).cast<String, Object?>());
}
