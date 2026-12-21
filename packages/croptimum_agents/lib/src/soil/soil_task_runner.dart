import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../pest/pest_finding.dart' show questionValueType;
import '../synthesis/value_format.dart';
import 'soil_finding.dart';
import 'soil_rules.dart';

const soilImplementationVersion = 'soil-1';

/// Longest passage a soil answer quotes, in characters.
const soilMaxPassageLength = 280;

/// Passages a guidance answer quotes.
const soilMaxPassages = 2;

/// Runs the four soil operations against the offline soil packs.
///
/// Every number it reports is copied from a pack (a table cell, a map cell) or
/// derived from one by a fixed rule written here. Nothing here uses a language
/// model, and nothing throws: failures become a failed [TaskOutcome].
class SoilTaskRunner implements TaskRunner {
  SoilTaskRunner({
    required this.knowledge,
    required this.map,
    DateTime Function()? clock,
    this.policy = const FreshnessPolicy(),
  }) : _clock = clock ?? DateTime.now;

  final SoilKnowledge knowledge;
  final SoilMap map;
  final DateTime Function() _clock;
  final FreshnessPolicy policy;

  static const _operations = {
    soilFertilizerOperation,
    soilProfileOperation,
    soilTestOperation,
    soilGuidanceOperation,
  };

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    if (!_operations.contains(request.correlation.operationId)) {
      return _failed(request, TaskFailureCode.unsupported, 'Not a soil task.');
    }
    if (!request.deadline.isAfter(_clock().toUtc())) {
      return _failed(request, TaskFailureCode.timeout, 'The deadline passed.');
    }
    try {
      return await Future.any<TaskOutcome>([
        _dispatch(request),
        request.cancellation.then<TaskOutcome>((_) => throw const _Cancelled()),
      ]);
    } on _Cancelled {
      return _failed(
        request,
        TaskFailureCode.cancelled,
        'Cancelled.',
        status: TaskResultStatus.cancelled,
      );
    } on _Invalid catch (e) {
      return _failed(request, TaskFailureCode.invalidInput, e.detail);
    } on PortException catch (e) {
      return switch (e.code) {
        PortErrorCode.unavailable => _failed(
          request,
          TaskFailureCode.unavailable,
          'The offline soil information cannot be read.',
          gaps: const [gapSoilUnavailable],
        ),
        PortErrorCode.timeout => _failed(
          request,
          TaskFailureCode.timeout,
          'Reading the offline soil information took too long.',
        ),
        PortErrorCode.invalidArgument => _failed(
          request,
          TaskFailureCode.invalidInput,
          'The offline soil information cannot answer this input.',
        ),
        PortErrorCode.corrupt => _failed(
          request,
          TaskFailureCode.badResult,
          'The offline soil information is damaged.',
        ),
      };
    }
  }

  Future<TaskOutcome> _dispatch(TaskInvocation request) =>
      switch (request.correlation.operationId) {
        soilFertilizerOperation => _fertilizer(request),
        soilProfileOperation => _profile(request),
        soilTestOperation => _test(request),
        _ => _guidance(request),
      };

  // soil.fertilizer ----------------------------------------------------------

  Future<TaskOutcome> _fertilizer(TaskInvocation request) async {
    final name = _required<String>(request, 'crop', cropValueType, 'A crop');
    final location = _optional<GeoLocation>(
      request,
      'location',
      locationValueType,
    );
    final area = _optional<FieldArea>(request, 'area', areaValueType);
    final conditions = _optional<FertilizerConditions>(
      request,
      'conditions',
      fertilizerConditionsValueType,
    );
    final evidence = _EvidenceBuilder(this, request, _clock().toUtc());
    final info = await knowledge.packInfo();

    final crop = await _resolveOne(name);
    if (crop == null) return _cropUnknown(request, name, evidence, info);

    final schedules = await knowledge.schedules(crop.cropId);
    if (schedules.isEmpty) {
      return _noSchedule(request, crop, evidence, info);
    }

    // The zone comes from the farmer, else from the map at their location.
    final cell = location == null ? null : await map.cellAt(location);
    final mapZone = cell?.zone?.climaticZone;
    final selection = selectSchedules(
      schedules,
      zone: mapZone,
      conditions: conditions,
    );
    if (selection.matches.isEmpty) {
      // What the farmer said rules every table out: show what exists.
      return _choices(request, crop, schedules, schedules, evidence, info, {
        for (final d in selectSchedules(schedules).differing) d,
      });
    }
    if (selection.matches.length > 1) {
      return _choices(
        request,
        crop,
        selection.matches,
        schedules,
        evidence,
        info,
        selection.differing,
      );
    }

    final schedule = selection.matches.single;
    final areaHa = area == null ? null : areaTenThousandthsHa(area);
    final perPlant = schedule.unit == ScheduleUnit.gramsPerPlant;
    final plan = FertilizerPlan(
      scheduleId: schedule.scheduleId,
      label: schedule.label,
      unit: schedule.unit,
      note: schedule.note,
      areaTenThousandthsHa: perPlant ? null : areaHa,
      stages: [
        for (final stage in schedule.stages)
          PlanStage(
            label: stage.label,
            amounts: [
              for (final amount in stage.amounts)
                PlanAmount(
                  fertilizer: amount.fertilizer,
                  amountTenths: amount.amountTenths,
                  soilTestAdvised: amount.soilTestAdvised,
                  fieldTotalTenths:
                      perPlant || areaHa == null || amount.amountTenths == null
                      ? null
                      : fieldTotalTenths(amount.amountTenths!, areaHa),
                ),
            ],
          ),
      ],
    );
    evidence.document(
      soilScheduleEvidenceId,
      schedule.source,
      info,
      schedule.locator,
    );
    final usedZone =
        mapZone != null &&
        conditions?.zone == null &&
        schedule.conditions.zones != null;
    if (usedZone) evidence.zone(cell!, await map.packInfo());
    final finding = SoilFinding(
      kind: SoilFindingKind.fertilizer,
      cropName: crop.displayName,
      plan: plan,
      site: usedZone
          ? SiteProfile(zoneCode: cell!.zone!.code, climaticZone: mapZone)
          : null,
      sources: evidence.notes,
    );
    return _success(request, finding, evidence, [
      if (perPlant && area != null) gapSoilAreaPerPlant,
    ]);
  }

  Future<TaskOutcome> _choices(
    TaskInvocation request,
    SoilCrop crop,
    List<FertilizerSchedule> matches,
    List<FertilizerSchedule> all,
    _EvidenceBuilder evidence,
    PackInfo info,
    Set<ScheduleDimension> differing,
  ) async {
    final first = matches.first;
    evidence.document(
      soilScheduleEvidenceId,
      first.source,
      info,
      first.locator,
    );
    return _success(
      request,
      SoilFinding(
        kind: SoilFindingKind.fertilizer,
        cropName: crop.displayName,
        choices: choiceLabels(matches, differing),
        needs: [for (final d in differing) ScheduleNeed.values[d.index]],
        sources: evidence.notes,
      ),
      evidence,
      const [gapSoilScheduleAmbiguous],
    );
  }

  Future<TaskOutcome> _noSchedule(
    TaskInvocation request,
    SoilCrop crop,
    _EvidenceBuilder evidence,
    PackInfo info,
  ) async {
    final passages = await _passages(
      '${crop.displayName} fertilizer',
      evidence,
      info,
      limit: 1,
      mustMention: crop.displayName,
    );
    return _success(
      request,
      SoilFinding(
        kind: SoilFindingKind.fertilizer,
        cropName: crop.displayName,
        passages: passages,
        sources: evidence.notes,
      ),
      evidence,
      const [gapSoilNoSchedule],
    );
  }

  Future<TaskOutcome> _cropUnknown(
    TaskInvocation request,
    String name,
    _EvidenceBuilder evidence,
    PackInfo info,
  ) async {
    final passages = await _passages(
      '$name fertilizer',
      evidence,
      info,
      limit: 1,
      mustMention: name,
    );
    if (passages.isEmpty) {
      throw const _Invalid('No soil information was found for this crop.');
    }
    return _success(
      request,
      SoilFinding(
        kind: SoilFindingKind.fertilizer,
        cropName: name.trim(),
        passages: passages,
        sources: evidence.notes,
      ),
      evidence,
      const [gapSoilCropUnknown],
    );
  }

  // soil.profile -------------------------------------------------------------

  Future<TaskOutcome> _profile(TaskInvocation request) async {
    final location = _required<GeoLocation>(
      request,
      'location',
      locationValueType,
      'A location',
    );
    final cropName = _optional<String>(request, 'crop', cropValueType);
    final evidence = _EvidenceBuilder(this, request, _clock().toUtc());
    final mapInfo = await map.packInfo();
    final cell = await map.cellAt(location);
    if (cell == null) {
      throw const _Invalid('The soil map has no data for this place.');
    }

    final zone = cell.zone;
    final ph = topsoil(cell, SoilProperty.ph);
    final site = SiteProfile(
      zoneCode: zone?.code,
      climaticZone: zone?.climaticZone,
      elevationBand: zone?.elevationBand,
      majorSoil: zone?.majorSoil,
      rainfallMm: zone?.rainfallMm,
      phHundredths: ph,
      organicCarbonTenths: topsoil(cell, SoilProperty.organicCarbon),
      clayTenths: topsoil(cell, SoilProperty.clay),
      sandTenths: topsoil(cell, SoilProperty.sand),
      siltTenths: topsoil(cell, SoilProperty.silt),
      cecTenths: topsoil(cell, SoilProperty.cec),
      availableWaterThousandths: availableWater(cell),
    );
    if (site.hasSoil) evidence.map(cell, mapInfo);
    if (site.hasZone) evidence.zone(cell, mapInfo);

    PhCheck? check;
    String? displayName;
    final gaps = <String>[if (!site.hasSoil) gapSoilNoSoilValues];
    if (cropName != null && cropName.trim().isNotEmpty) {
      final crop = await _resolveOne(cropName);
      displayName = crop?.displayName;
      final range = crop?.phRange;
      if (range != null && ph != null) {
        check = PhCheck(
          minTenths: range.minTenths,
          maxTenths: range.maxTenths,
          phHundredths: ph,
        );
        final info = await knowledge.packInfo();
        evidence.document(
          soilCropPhEvidenceId,
          range.source,
          info,
          'crop/${crop!.cropId}/ph',
        );
      } else if (crop != null && range == null) {
        gaps.add(gapSoilNoCropRange);
      }
    }
    return _success(
      request,
      SoilFinding(
        kind: SoilFindingKind.profile,
        cropName: displayName,
        site: site,
        phCheck: check,
        sources: evidence.notes,
      ),
      evidence,
      gaps,
    );
  }

  // soil.test ----------------------------------------------------------------

  Future<TaskOutcome> _test(TaskInvocation request) async {
    final name = _required<String>(request, 'crop', cropValueType, 'A crop');
    final test = _required<SoilTestValues>(
      request,
      'test',
      soilTestValueType,
      'A soil test',
    );
    final evidence = _EvidenceBuilder(this, request, _clock().toUtc());
    final info = await knowledge.packInfo();
    final crop = await _resolveOne(name);
    if (crop == null) {
      throw const _Invalid('The crop was not found in the soil guides.');
    }
    evidence.user(test);

    final range = crop.phRange;
    final gaps = <String>[];
    PhCheck? check;
    var needsLime = true;
    if (range == null) {
      gaps.add(gapSoilNoCropRange);
    } else {
      check = PhCheck(
        minTenths: range.minTenths,
        maxTenths: range.maxTenths,
        phHundredths: test.phTenths * 10,
      );
      evidence.document(
        soilCropPhEvidenceId,
        range.source,
        info,
        'crop/${crop.cropId}/ph',
      );
      needsLime = test.phTenths < range.minTenths;
    }

    var lime = const <LimeRow>[];
    if (needsLime) {
      final rates = limeRows(
        await knowledge.limeRates(),
        test.phTenths,
        texture: test.texture,
      );
      lime = [
        for (final r in rates)
          LimeRow(
            phTenths: r.phTenths,
            texture: r.texture,
            kgPerHectare: r.kgPerHectare,
          ),
      ];
      if (rates.isNotEmpty) {
        evidence.document(soilLimeEvidenceId, rates.first.source, info, 'lime');
      }
    }
    return _success(
      request,
      SoilFinding(
        kind: SoilFindingKind.test,
        cropName: crop.displayName,
        phCheck: check,
        testPhTenths: test.phTenths,
        limeTexture: test.texture,
        lime: lime,
        sources: evidence.notes,
      ),
      evidence,
      gaps,
    );
  }

  // soil.guidance ------------------------------------------------------------

  Future<TaskOutcome> _guidance(TaskInvocation request) async {
    final question = _required<String>(
      request,
      'question',
      questionValueType,
      'A question',
    );
    final cropName = _optional<String>(request, 'crop', cropValueType);
    final evidence = _EvidenceBuilder(this, request, _clock().toUtc());
    final info = await knowledge.packInfo();
    final crop = cropName == null ? null : await _resolveOne(cropName);
    final passages = await _passages(
      [question, ?crop?.displayName].join(' '),
      evidence,
      info,
      limit: soilMaxPassages,
    );
    if (passages.isEmpty) {
      throw const _Invalid('The soil guides have nothing on this question.');
    }
    return _success(
      request,
      SoilFinding(
        kind: SoilFindingKind.guidance,
        cropName: crop?.displayName,
        passages: passages,
        sources: evidence.notes,
      ),
      evidence,
      const [],
    );
  }

  // Shared -------------------------------------------------------------------

  /// The crop a name names, or null when it names none or more than one.
  Future<SoilCrop?> _resolveOne(String name) async {
    final crops = await knowledge.resolveCrop(name);
    return crops.length == 1 ? crops.single : null;
  }

  Future<List<PassageQuote>> _passages(
    String query,
    _EvidenceBuilder evidence,
    PackInfo info, {
    required int limit,
    String? mustMention,
  }) async {
    final hits = await knowledge.search(query, limit: limit * 4);
    final needle = mustMention?.trim().toLowerCase();
    final quotes = <PassageQuote>[];
    for (final hit in hits) {
      if (quotes.length == limit) break;
      if (needle != null &&
          !'${hit.heading} ${hit.body}'.toLowerCase().contains(needle)) {
        continue;
      }
      final id = evidence.passage(hit, info);
      quotes.add(
        PassageQuote(
          passageId: hit.passageId,
          evidenceId: id,
          heading: hit.heading,
          text: shortenPassage(hit.body),
        ),
      );
    }
    return quotes;
  }

  T _required<T>(
    TaskInvocation request,
    String port,
    ValueType type,
    String what,
  ) {
    final value = _optional<T>(request, port, type);
    if (value == null || (value is String && value.trim().isEmpty)) {
      throw _Invalid('$what is needed.');
    }
    return value;
  }

  T? _optional<T>(TaskInvocation request, String port, ValueType type) {
    final input = request.inputs[port];
    if (input == null) return null;
    final value = input.value;
    if (input.type != type || value is! T) {
      throw _Invalid('The $port input has the wrong type.');
    }
    return value as T;
  }

  TaskOutcome _success(
    TaskInvocation request,
    SoilFinding finding,
    _EvidenceBuilder evidence,
    List<String> gaps,
  ) {
    final now = evidence.now;
    return TaskOutcome(
      correlation: request.correlation,
      status: gaps.isEmpty
          ? TaskResultStatus.succeeded
          : TaskResultStatus.partial,
      payload: TypedValue(type: soilFindingValueType, value: finding),
      reads: request.reads,
      evidence: evidence.references,
      gaps: gaps,
      outputDigest: canonicalDigest(finding.toCanonical()),
      producedAt: now,
      implementationVersion: soilImplementationVersion,
    );
  }

  TaskOutcome _failed(
    TaskInvocation request,
    TaskFailureCode code,
    String detail, {
    List<String> gaps = const [],
    TaskResultStatus status = TaskResultStatus.failed,
  }) => TaskOutcome(
    correlation: request.correlation,
    status: status,
    reads: request.reads,
    gaps: gaps,
    failure: TaskFailure(
      code: code,
      retryable: code == TaskFailureCode.unavailable,
      safeDetail: detail,
    ),
    producedAt: _clock().toUtc(),
    implementationVersion: soilImplementationVersion,
  );
}

/// How the answer names the tables a farmer can pick from.
///
/// Table labels name the zone and water, but not always what else tells two
/// tables apart, so the differing conditions are added. When that makes more
/// labels than an answer lists, the plain labels are listed once each and the
/// answer asks for the rest.
List<String> choiceLabels(
  List<FertilizerSchedule> schedules,
  Set<ScheduleDimension> differing,
) {
  List<String> unique(Iterable<String> labels) => labels.toSet().toList();
  final plain = unique(schedules.map((s) => s.label));
  if (plain.length == schedules.length) return plain;
  final detailed = unique([
    for (final s in schedules) _detailedLabel(s, differing),
  ]);
  return detailed.length <= soilMaxListedChoices ? detailed : plain;
}

String _detailedLabel(FertilizerSchedule s, Set<ScheduleDimension> differing) {
  final c = s.conditions;
  final age = c.varietyAgeTenthsMonths;
  final habit = c.growthHabit;
  final cropping = c.cropping;
  return [
    s.label,
    if (differing.contains(ScheduleDimension.varietyAge) && age != null)
      '${formatTenths(age)} month varieties',
    if (differing.contains(ScheduleDimension.growthHabit) && habit != null)
      habit == GrowthHabit.pole ? 'pole type' : 'bush type',
    if (differing.contains(ScheduleDimension.cropping) && cropping != null)
      cropping == CroppingSystem.upland ? 'upland' : 'rice-based land',
    if (differing.contains(ScheduleDimension.district))
      if (c.districts case final districts?)
        'for ${districts.join(', ')}'
      else if (c.excludedDistricts case final excluded?)
        'outside ${excluded.join(', ')}',
  ].join(', ');
}

/// Shortens a passage to [soilMaxPassageLength] at a word boundary.
String shortenPassage(String text) {
  final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (clean.length <= soilMaxPassageLength) return clean;
  final cut = clean.substring(0, soilMaxPassageLength);
  final space = cut.lastIndexOf(' ');
  return '${space > 0 ? cut.substring(0, space) : cut}…';
}

/// Collects the evidence of one result, and the source names the answer uses.
final class _EvidenceBuilder {
  _EvidenceBuilder(this._runner, this._request, this.now);

  final SoilTaskRunner _runner;
  final TaskInvocation _request;
  final DateTime now;
  final List<EvidenceReference> references = [];
  final List<SourceNote> notes = [];
  final Map<String, String> _passageIds = {};

  String get _taskId => _request.correlation.taskId;

  void _add(EvidenceReference Function(Freshness) build, SourceNote note) {
    if (references.any((r) => r.id == note.evidenceId)) return;
    final draft = build(Freshness.unknown);
    references.add(build(_runner.policy.assess(draft, now: now)));
    notes.add(note);
  }

  DateTime _retrieved(SoilSource source) => source.snapshotDate ?? now;

  void document(String id, SoilSource source, PackInfo info, String locator) =>
      _add(
        (freshness) => EvidenceReference(
          id: id,
          version: 1,
          taskId: _taskId,
          sourceId: source.sourceId,
          sourceVersion: info.packVersion,
          kind: EvidenceKind.document,
          locator: locator,
          sha256: source.sha256,
          retrievedAt: _retrieved(source),
          freshness: freshness,
        ),
        SourceNote(
          evidenceId: id,
          title: source.title,
          snapshotDate: _date(source.snapshotDate),
        ),
      );

  void map(SoilCell cell, PackInfo info) => _add(
    (freshness) => EvidenceReference(
      id: soilMapEvidenceId,
      version: 1,
      taskId: _taskId,
      sourceId: cell.source.sourceId,
      sourceVersion: info.packVersion,
      kind: EvidenceKind.model,
      locator: 'cell/${cell.cellId}',
      sha256: cell.source.sha256,
      retrievedAt: _retrieved(cell.source),
      // A modelled 1 km grid value, not a measurement of this field.
      uncertainty: 'modelled_1km_grid',
      freshness: freshness,
    ),
    SourceNote(
      evidenceId: soilMapEvidenceId,
      title: cell.source.title,
      snapshotDate: _date(cell.source.snapshotDate),
    ),
  );

  void zone(SoilCell cell, PackInfo info) => document(
    soilZoneEvidenceId,
    cell.zoneSource,
    info,
    'zone/${cell.zone!.code}',
  );

  void user(SoilTestValues test) => _add(
    (freshness) => EvidenceReference(
      id: soilTestEvidenceId,
      version: 1,
      taskId: _taskId,
      sourceId: 'farmer-soil-test',
      sourceVersion: '1',
      kind: EvidenceKind.user,
      locator: 'test',
      sha256: canonicalDigest(test.toCanonical()),
      retrievedAt: now,
      freshness: freshness,
    ),
    const SourceNote(evidenceId: soilTestEvidenceId, title: 'your soil test'),
  );

  /// One evidence per source; passages from one page share it.
  String passage(SoilPassage passage, PackInfo info) {
    final source = passage.source;
    final known = _passageIds[source.sourceId];
    if (known != null) return known;
    final id = 'P${_passageIds.length + 1}';
    _passageIds[source.sourceId] = id;
    document(id, source, info, 'passage/${passage.passageId}');
    return id;
  }

  static String? _date(DateTime? date) =>
      date?.toIso8601String().substring(0, 10);
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class _Invalid implements Exception {
  const _Invalid(this.detail);

  final String detail;
}
