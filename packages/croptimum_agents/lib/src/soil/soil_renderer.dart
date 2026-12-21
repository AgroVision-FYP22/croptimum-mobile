import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../synthesis/draft.dart';
import '../synthesis/finding_renderer.dart';
import '../synthesis/value_format.dart';
import 'soil_finding.dart';
import 'soil_payload_view.dart';
import 'soil_rules.dart';

/// How many schedule labels an ambiguous answer lists.
const soilMaxListedChoices = 6;

/// Words a soil result.
///
/// - A fertilizer schedule is a fact that cites the table it was copied from;
///   every amount is a bound value the Judge checks against the payload.
/// - Every source gets a caveat with its copy date; a fertilizer or lime
///   amount also tells the farmer to confirm with an Agriculture Instructor.
/// - Map values are called modelled values for a 1 km square, not a test.
/// - Anything missing is a limitation from the result's gaps.
class SoilFindingRenderer implements FindingRenderer {
  const SoilFindingRenderer();

  @override
  ValueType get type => soilFindingValueType;

  @override
  Set<OperationId> get operationIds => {
    soilFertilizerOperation,
    soilProfileOperation,
    soilTestOperation,
    soilGuidanceOperation,
  };

  @override
  String get unavailableKey => 'soil.unavailable';

  @override
  List<Fragment> render(TaskOutcome result, RenderContext context) {
    final taskId = result.correlation.taskId;
    final finding = result.payload?.value;
    if (finding is! SoilFinding) {
      return [
        Fragment(
          key: 'gap.unsupported_finding',
          kind: ClaimKind.limitation,
          taskId: taskId,
          args: {'task': taskId},
        ),
      ];
    }
    final r = _Render(result, finding, context);
    switch (finding.kind) {
      case SoilFindingKind.fertilizer:
        r.fertilizer();
      case SoilFindingKind.profile:
        r.profile();
      case SoilFindingKind.test:
        r.test();
      case SoilFindingKind.guidance:
        r.passages();
    }
    r.gaps();
    r.sourceCaveats();
    return r.out;
  }
}

final class _Render {
  _Render(this.result, this.finding, this.context);

  final TaskOutcome result;
  final SoilFinding finding;
  final RenderContext context;
  final List<Fragment> out = [];

  /// Evidence whose source caveat asks to confirm with an Instructor.
  final Set<String> _confirm = {};

  String get taskId => result.correlation.taskId;
  String get crop => finding.cropName ?? 'this crop';

  EvidenceReference? _evidence(String id) {
    for (final e in result.evidence) {
      if (e.id == id) return e;
    }
    return null;
  }

  Citation? _cite(String id) {
    final evidence = _evidence(id);
    if (evidence == null) return null;
    final freshness = context.policy.assess(evidence, now: context.now);
    return Citation(
      evidenceId: evidence.id,
      evidenceVersion: evidence.version,
      shownAs: freshness,
      shownIssuedAt: freshness == Freshness.unknown ? null : evidence.issuedAt,
    );
  }

  BoundValue _bound(String field, int value, String unit, String evidenceId) =>
      BoundValue(
        taskId: taskId,
        field: field,
        value: value,
        unit: unit,
        evidenceId: evidenceId,
        evidenceVersion: _evidence(evidenceId)!.version,
      );

  void _fact(
    String key,
    Map<String, String> args,
    List<String> evidenceIds, {
    List<BoundValue> values = const [],
    bool optional = false,
  }) {
    final citations = [for (final id in evidenceIds) ?_cite(id)];
    if (citations.length != evidenceIds.length) return;
    out.add(
      Fragment(
        key: key,
        kind: ClaimKind.fact,
        taskId: taskId,
        args: args,
        citations: citations,
        values: values,
        optional: optional,
      ),
    );
  }

  void _caveat(
    String key,
    String evidenceId, {
    Map<String, String> args = const {},
  }) {
    final citation = _cite(evidenceId);
    if (citation == null) return;
    out.add(
      Fragment(
        key: key,
        kind: ClaimKind.caveat,
        taskId: taskId,
        args: args,
        citations: [citation],
      ),
    );
  }

  void _limitation(String key, [Map<String, String> args = const {}]) =>
      out.add(
        Fragment(
          key: key,
          kind: ClaimKind.limitation,
          taskId: taskId,
          args: args,
        ),
      );

  // Fertilizer ---------------------------------------------------------------

  void fertilizer() {
    final plan = finding.plan;
    if (plan != null) {
      _plan(plan);
    } else if (finding.choices.isNotEmpty) {
      _choices();
    }
    passages();
  }

  void _plan(FertilizerPlan plan) {
    const id = soilScheduleEvidenceId;
    _confirm.add(id);
    final perHa = plan.unit == ScheduleUnit.kgPerHectare;
    _fact(
      'soil.fert_intro',
      {
        'crop': crop,
        'label': plan.label,
        'unit': perHa ? 'kg per hectare' : 'grams per plant',
      },
      [id],
    );
    final zone = finding.site;
    if (zone?.zoneCode != null && zone?.climaticZone != null) {
      _fact(
        'soil.fert_zone',
        {'zone': _zoneName(zone!.climaticZone!), 'code': zone.zoneCode!},
        [soilZoneEvidenceId],
        optional: true,
      );
    }

    var footnote = false;
    for (var i = 0; i < plan.stages.length; i++) {
      final stage = plan.stages[i];
      final applied = [
        for (final a in stage.amounts)
          if (a.amountTenths != null) a,
      ];
      footnote |= applied.any((a) => a.soilTestAdvised);
      final amounts = applied.isEmpty
          ? 'nothing'
          : [
              for (final a in applied)
                '${_fertilizerName(a.fertilizer)} '
                    '${formatTenths(a.amountTenths!)}'
                    '${a.soilTestAdvised ? '*' : ''}',
            ].join(', ');
      final values = [
        for (final a in applied)
          _bound(
            SoilFields.amount(i, a.fertilizer, plan.unit),
            a.amountTenths!,
            perHa ? tenthsKgPerHa : tenthsGramsPerPlant,
            id,
          ),
      ];
      final totals = [
        for (final a in applied)
          if (a.fieldTotalTenths != null) a,
      ];
      if (totals.isEmpty) {
        _fact(
          'soil.fert_stage',
          {'stage': stage.label, 'amounts': amounts},
          [id],
          values: values,
        );
      } else {
        _fact(
          'soil.fert_stage_field',
          {
            'stage': stage.label,
            'amounts': amounts,
            // Same order as the amounts, so the names are not repeated.
            'totals': [
              for (final a in totals) formatTenths(a.fieldTotalTenths!),
            ].join(', '),
          },
          [id],
          values: [
            ...values,
            for (final a in totals)
              _bound(
                SoilFields.fieldTotal(i, a.fertilizer),
                a.fieldTotalTenths!,
                tenthsKg,
                id,
              ),
          ],
        );
      }
    }
    if (footnote) _caveat('soil.fert_soil_test', id);
    if (plan.note case final note?) {
      _caveat('soil.fert_note', id, args: {'note': note});
    }
    if (plan.areaTenThousandthsHa != null) {
      _caveat('soil.fert_field_rounded', id);
    } else if (perHa) {
      out.add(
        Fragment(
          key: 'soil.fert_acre',
          kind: ClaimKind.caveat,
          taskId: taskId,
          citations: [_cite(id)!],
          optional: true,
        ),
      );
    }
  }

  void _choices() {
    const id = soilScheduleEvidenceId;
    final listed = finding.choices.take(soilMaxListedChoices).join('; ');
    final more = finding.choices.length - soilMaxListedChoices;
    _fact(
      more > 0 ? 'soil.fert_choices_more' : 'soil.fert_choices',
      {'crop': crop, 'choices': listed, if (more > 0) 'count': '$more'},
      [id],
    );
  }

  // Profile ------------------------------------------------------------------

  void profile() {
    final site = finding.site!;
    const zoneId = soilZoneEvidenceId;
    const mapId = soilMapEvidenceId;
    if (site.zoneCode != null && site.climaticZone != null) {
      _fact(
        site.majorSoil == null ? 'soil.zone' : 'soil.zone_soil',
        {
          'code': site.zoneCode!,
          'zone': _zoneName(site.climaticZone!),
          'band': '${site.elevationBand ?? 'low'} country',
          if (site.majorSoil != null) 'soil': site.majorSoil!,
        },
        [zoneId],
      );
      if (site.rainfallMm != null) {
        _fact(
          'soil.rainfall',
          {'rain': '${site.rainfallMm}'},
          [zoneId],
          values: [
            _bound(
              SoilFields.siteRainfall,
              site.rainfallMm!,
              millimetres,
              zoneId,
            ),
          ],
          optional: true,
        );
      }
    }
    if (!site.hasSoil) return;

    if (site.phHundredths case final ph?) {
      _fact(
        'soil.topsoil_ph',
        {'ph': formatHundredths(ph), 'band': _phBandName(phBand(ph))},
        [mapId],
        values: [_bound(SoilFields.sitePh, ph, hundredthsPh, mapId)],
      );
    }
    if (site.clayTenths != null &&
        site.sandTenths != null &&
        site.siltTenths != null) {
      final texture = textureClass(
        clayTenths: site.clayTenths!,
        sandTenths: site.sandTenths!,
        siltTenths: site.siltTenths!,
      );
      _fact(
        'soil.topsoil_texture',
        {
          'texture': _textureName(texture),
          'clay': formatTenths(site.clayTenths!),
          'sand': formatTenths(site.sandTenths!),
        },
        [mapId],
        values: [
          _bound(SoilFields.siteClay, site.clayTenths!, tenthsPercent, mapId),
          _bound(SoilFields.siteSand, site.sandTenths!, tenthsPercent, mapId),
        ],
      );
    }
    if (site.organicCarbonTenths case final oc?) {
      _fact(
        'soil.topsoil_oc',
        {'oc': formatTenths(oc), 'level': _levelName(organicCarbonLevel(oc))},
        [mapId],
        values: [
          _bound(SoilFields.siteOrganicCarbon, oc, tenthsPercent, mapId),
        ],
      );
    }
    if (site.cecTenths case final cec?) {
      _fact(
        'soil.topsoil_cec',
        {'cec': formatTenths(cec), 'level': _levelName(cecLevel(cec))},
        [mapId],
        values: [_bound(SoilFields.siteCec, cec, tenthsCmolPerKg, mapId)],
        optional: true,
      );
    }
    if (site.availableWaterThousandths case final awc?) {
      _fact(
        'soil.topsoil_water',
        {'awc': formatThousandths(awc), 'level': _levelName(waterLevel(awc))},
        [mapId],
        values: [_bound(SoilFields.siteWater, awc, thousandthsVolume, mapId)],
        optional: true,
      );
    }
    if (finding.phCheck case final check?) {
      _fact(
        switch (_verdict(check)) {
          PhVerdict.below => 'soil.crop_ph_below',
          PhVerdict.within => 'soil.crop_ph_within',
          PhVerdict.above => 'soil.crop_ph_above',
        },
        {
          'crop': crop,
          'min': formatTenths(check.minTenths),
          'max': formatTenths(check.maxTenths),
          'ph': formatHundredths(check.phHundredths),
        },
        [soilCropPhEvidenceId, mapId],
        values: [
          _bound(
            SoilFields.cropPhMin,
            check.minTenths,
            tenthsPh,
            soilCropPhEvidenceId,
          ),
          _bound(
            SoilFields.cropPhMax,
            check.maxTenths,
            tenthsPh,
            soilCropPhEvidenceId,
          ),
          _bound(SoilFields.sitePh, check.phHundredths, hundredthsPh, mapId),
        ],
      );
    }
    _caveat('soil.map_caveat', mapId);
  }

  // Soil test ----------------------------------------------------------------

  void test() {
    const userId = soilTestEvidenceId;
    final ph = finding.testPhTenths!;
    final phValue = _bound(SoilFields.testPh, ph, tenthsPh, userId);
    if (finding.phCheck case final check?) {
      _fact(
        switch (_verdict(check)) {
          PhVerdict.below => 'soil.test_below',
          PhVerdict.within => 'soil.test_within',
          PhVerdict.above => 'soil.test_above',
        },
        {
          'crop': crop,
          'ph': formatTenths(ph),
          'min': formatTenths(check.minTenths),
          'max': formatTenths(check.maxTenths),
        },
        [userId, soilCropPhEvidenceId],
        values: [
          phValue,
          _bound(
            SoilFields.cropPhMin,
            check.minTenths,
            tenthsPh,
            soilCropPhEvidenceId,
          ),
          _bound(
            SoilFields.cropPhMax,
            check.maxTenths,
            tenthsPh,
            soilCropPhEvidenceId,
          ),
        ],
      );
    } else {
      _fact(
        'soil.test_ph',
        {'ph': formatTenths(ph)},
        [userId],
        values: [phValue],
      );
    }
    _caveat('soil.user_test', userId);
    _lime(ph);
  }

  void _lime(int ph) {
    if (finding.lime.isEmpty) return;
    const id = soilLimeEvidenceId;
    _confirm.add(id);
    final levels = finding.lime.map((r) => r.phTenths).toSet().toList()..sort();
    for (final level in levels) {
      final rows = [
        for (var i = 0; i < finding.lime.length; i++)
          if (finding.lime[i].phTenths == level) (i, finding.lime[i]),
      ];
      final textures = [
        for (final (_, row) in rows)
          '${_limeTextureName(row.texture)} ${row.kgPerHectare}',
      ].join(', ');
      _fact(
        'soil.lime_rows',
        {'ph': formatTenths(level), 'rates': textures},
        [id],
        values: [
          for (final (i, row) in rows) ...[
            _bound(SoilFields.limePh(i), row.phTenths, tenthsPh, id),
            _bound(SoilFields.limeKg(i), row.kgPerHectare, kgPerHa, id),
          ],
        ],
      );
    }
    if (!levels.contains(ph)) {
      _caveat(levels.length == 2 ? 'soil.lime_between' : 'soil.lime_edge', id);
    }
  }

  // Passages -----------------------------------------------------------------

  void passages() {
    for (final passage in finding.passages) {
      final heading = passage.heading.split(' > ').last;
      _fact(
        'soil.passage',
        {'heading': heading, 'text': passage.text},
        [passage.evidenceId],
      );
    }
  }

  // Gaps and sources ---------------------------------------------------------

  void gaps() {
    for (final reason in result.gaps) {
      switch (reason) {
        case gapSoilScheduleAmbiguous:
          final needs = finding.needs.map(_needName).toList();
          _limitation(needs.isEmpty ? 'soil.fert_pick' : 'soil.fert_need', {
            if (needs.isNotEmpty) 'needs': _joinOr(needs),
          });
        case gapSoilNoSchedule:
          _limitation('soil.fert_no_table', {'crop': crop});
        case gapSoilCropUnknown:
          _limitation('soil.crop_unknown', {'crop': crop});
        case gapSoilNoSoilValues:
          _limitation('soil.no_soil_values');
        case gapSoilNoCropRange:
          _limitation('soil.no_crop_range', {'crop': crop});
        case gapSoilAreaPerPlant:
          _limitation('soil.area_per_plant');
        case gapSoilUnavailable:
          _limitation('soil.unavailable');
        default:
          _limitation('gap.generic');
      }
    }
  }

  /// One caveat per cited document, saying where it came from and when it
  /// was copied. The map and the farmer's test have their own caveats.
  void sourceCaveats() {
    final cited = <String>{
      for (final fragment in out)
        if (fragment.kind == ClaimKind.fact)
          for (final c in fragment.citations) c.evidenceId,
    };
    for (final source in finding.sources) {
      final id = source.evidenceId;
      if (!cited.contains(id) ||
          id == soilMapEvidenceId ||
          id == soilTestEvidenceId) {
        continue;
      }
      _caveat(
        _confirm.contains(id) ? 'soil.source_confirm' : 'soil.source',
        id,
        args: {
          'title': source.title,
          'date': source.snapshotDate == null
              ? 'copy date unknown'
              : 'copied ${source.snapshotDate}',
        },
      );
    }
  }
}

PhVerdict _verdict(PhCheck check) {
  if (check.phHundredths < check.minTenths * 10) return PhVerdict.below;
  if (check.phHundredths > check.maxTenths * 10) return PhVerdict.above;
  return PhVerdict.within;
}

/// Whole hundredths as text: `525` is `5.25`.
String formatHundredths(int hundredths) {
  final sign = hundredths < 0 ? '-' : '';
  final magnitude = hundredths.abs();
  return '$sign${magnitude ~/ 100}.${(magnitude % 100).toString().padLeft(2, '0')}';
}

/// Whole thousandths as text: `123` is `0.123`.
String formatThousandths(int thousandths) {
  final sign = thousandths < 0 ? '-' : '';
  final magnitude = thousandths.abs();
  return '$sign${magnitude ~/ 1000}.${(magnitude % 1000).toString().padLeft(3, '0')}';
}

String _joinOr(List<String> items) => items.length < 2
    ? items.join()
    : '${items.sublist(0, items.length - 1).join(', ')} or ${items.last}';

String _fertilizerName(Fertilizer f) => switch (f) {
  Fertilizer.urea => 'Urea',
  Fertilizer.tsp => 'TSP',
  Fertilizer.mop => 'MOP',
  Fertilizer.zincSulphate => 'Zinc sulphate',
  Fertilizer.kieserite => 'Kieserite',
};

String _zoneName(ClimaticZone zone) => switch (zone) {
  ClimaticZone.wet => 'wet',
  ClimaticZone.intermediate => 'intermediate',
  ClimaticZone.dry => 'dry',
};

String _needName(ScheduleNeed need) => switch (need) {
  ScheduleNeed.zone => 'your zone (wet, intermediate or dry) or field location',
  ScheduleNeed.water => 'whether it is irrigated or rainfed',
  ScheduleNeed.cropping => 'whether it is upland or rice-based land',
  ScheduleNeed.district => 'your district',
  ScheduleNeed.growthHabit => 'whether it is a pole or bush type',
  ScheduleNeed.varietyAge => 'the variety age in months',
};

String _phBandName(PhBand band) => switch (band) {
  PhBand.extremelyAcidic => 'extremely acidic',
  PhBand.stronglyAcidic => 'strongly acidic',
  PhBand.moderatelyAcidic => 'moderately acidic',
  PhBand.slightlyAcidic => 'slightly acidic',
  PhBand.nearNeutral => 'near neutral',
  PhBand.slightlyAlkaline => 'neutral to slightly alkaline',
  PhBand.moderatelyAlkaline => 'moderately alkaline',
  PhBand.stronglyAlkaline => 'strongly alkaline',
};

String _levelName(Level level) => switch (level) {
  Level.veryLow => 'very low',
  Level.low => 'low',
  Level.moderate => 'moderate',
  Level.good => 'good',
  Level.high => 'high',
};

String _textureName(TextureClass texture) => switch (texture) {
  TextureClass.clay => 'clay',
  TextureClass.siltyClay => 'silty clay',
  TextureClass.sandyClay => 'sandy clay',
  TextureClass.clayLoam => 'clay loam',
  TextureClass.siltyClayLoam => 'silty clay loam',
  TextureClass.sandyClayLoam => 'sandy clay loam',
  TextureClass.loam => 'loam',
  TextureClass.siltLoam => 'silt loam',
  TextureClass.silt => 'silt',
  TextureClass.sandyLoam => 'sandy loam',
  TextureClass.loamySand => 'loamy sand',
  TextureClass.sand => 'sand',
};

String _limeTextureName(LimeTexture texture) => switch (texture) {
  LimeTexture.sandyLoam => 'sandy loam',
  LimeTexture.loam => 'loam',
  LimeTexture.clayLoam => 'clay loam',
};
