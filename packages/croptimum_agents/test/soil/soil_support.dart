import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../support/weather_support.dart' show testNow;

final doaSource = SoilSource(
  sourceId: 'doa-okra',
  title: 'Department of Agriculture: Okra',
  publisher: 'Department of Agriculture, Sri Lanka',
  url: 'https://doa.gov.lk/hordi-crop-okra/',
  snapshotDate: DateTime.utc(2026, 5, 1),
  sha256: 'a' * 64,
);

final paddySource = SoilSource(
  sourceId: 'doa-paddy',
  title: 'Rice Research and Development Institute: fertilizer',
  publisher: 'Department of Agriculture, Sri Lanka',
  url: 'https://doa.gov.lk/rrdi-fertilizer/',
  snapshotDate: null,
  sha256: 'b' * 64,
);

final limeSource = SoilSource(
  sourceId: 'doa-lime',
  title: 'Department of Agriculture: liming acid soils',
  publisher: 'Department of Agriculture, Sri Lanka',
  url: 'https://doa.gov.lk/lime/',
  snapshotDate: DateTime.utc(2026, 4, 2),
  sha256: 'c' * 64,
);

final soilDbSource = SoilSource(
  sourceId: 'lk-national-soil-database',
  title: 'National soil database of Sri Lanka (1 km grid)',
  publisher: 'Natural Resources Management Centre',
  url: 'https://example.org/soil-db',
  snapshotDate: null,
  sha256: 'd' * 64,
);

final zoneSource = SoilSource(
  sourceId: 'lk-agro-ecological-regions',
  title: 'Agro-ecological regions of Sri Lanka',
  publisher: 'Natural Resources Management Centre',
  url: 'https://example.org/aer',
  snapshotDate: DateTime.utc(2026, 3, 1),
  sha256: 'e' * 64,
);

final guideSource = SoilSource(
  sourceId: 'doa-soil-guide',
  title: 'Department of Agriculture: soil management',
  publisher: 'Department of Agriculture, Sri Lanka',
  url: 'https://doa.gov.lk/soil/',
  snapshotDate: DateTime.utc(2026, 2, 3),
  sha256: 'f' * 64,
);

FertilizerAmount amount(Fertilizer f, int? tenths, {bool test = false}) =>
    FertilizerAmount(
      fertilizer: f,
      amountTenths: tenths,
      soilTestAdvised: test,
      cellText: tenths == null ? '-' : '${tenths / 10}${test ? '*' : ''}',
    );

final okra = SoilCrop(
  cropId: 'okra',
  displayName: 'Okra',
  phRange: PhRange(
    minTenths: 60,
    maxTenths: 68,
    quote: 'Okra grows best at pH 6.0-6.8.',
    source: doaSource,
  ),
);

final okraSchedule = FertilizerSchedule(
  scheduleId: 'okra',
  label: 'Okra',
  unit: ScheduleUnit.kgPerHectare,
  source: doaSource,
  locator: 'okra#fertilizer',
  conditions: ScheduleConditions(),
  note: 'Apply with 10 t/ha of organic manure.',
  stages: [
    FertilizerStage(
      ordinal: 0,
      label: 'Basal',
      amounts: [
        amount(Fertilizer.urea, 650),
        amount(Fertilizer.tsp, 1100, test: true),
        amount(Fertilizer.mop, 650),
      ],
    ),
    FertilizerStage(
      ordinal: 1,
      label: 'Top dressing (4 weeks)',
      amounts: [
        amount(Fertilizer.urea, 650),
        amount(Fertilizer.tsp, null),
        amount(Fertilizer.mop, 325),
      ],
    ),
  ],
);

final paddy = SoilCrop(cropId: 'paddy', displayName: 'Paddy');

FertilizerSchedule paddySchedule(
  String id,
  Set<ClimaticZone> zones,
  WaterRegime water,
) => FertilizerSchedule(
  scheduleId: id,
  label: 'Paddy, ${zones.map((z) => z.name).join('/')}, ${water.name}',
  unit: ScheduleUnit.kgPerHectare,
  source: paddySource,
  locator: 'paddy#$id',
  conditions: ScheduleConditions(zones: zones, water: water),
  stages: [
    FertilizerStage(
      ordinal: 0,
      label: 'Basal',
      amounts: [amount(Fertilizer.tsp, 625), amount(Fertilizer.mop, 500)],
    ),
    FertilizerStage(
      ordinal: 1,
      label: '2 weeks',
      amounts: [amount(Fertilizer.urea, 500)],
    ),
  ],
);

final paddySchedules = [
  paddySchedule('paddy-wet-irrigated', {
    ClimaticZone.wet,
  }, WaterRegime.irrigated),
  paddySchedule('paddy-wet-rainfed', {ClimaticZone.wet}, WaterRegime.rainfed),
  paddySchedule('paddy-izdz-irrigated', {
    ClimaticZone.intermediate,
    ClimaticZone.dry,
  }, WaterRegime.irrigated),
  paddySchedule('paddy-izdz-rainfed', {
    ClimaticZone.intermediate,
    ClimaticZone.dry,
  }, WaterRegime.rainfed),
];

final chilli = SoilCrop(cropId: 'chilli', displayName: 'Chilli');

final chilliSchedule = FertilizerSchedule(
  scheduleId: 'chilli',
  label: 'Chilli',
  unit: ScheduleUnit.gramsPerPlant,
  source: doaSource,
  locator: 'chilli#fertilizer',
  conditions: ScheduleConditions(),
  stages: [
    FertilizerStage(
      ordinal: 0,
      label: 'Basal',
      amounts: [amount(Fertilizer.urea, 25)],
    ),
  ],
);

final cassava = SoilCrop(cropId: 'cassava', displayName: 'Cassava');

List<LimeRate> limeTable() => [
  for (final (ph, rates) in [
    (45, [5000, 6250, 7500]),
    (50, [3750, 5000, 6250]),
    (55, [2500, 3750, 5000]),
  ])
    for (final (i, texture) in LimeTexture.values.indexed)
      LimeRate(
        phTenths: ph,
        texture: texture,
        kgPerHectare: rates[i],
        source: limeSource,
      ),
];

final passages = [
  SoilPassage(
    passageId: 11,
    heading: 'Soil > Organic matter',
    body:
        'Adding compost or well rotted manure improves soil structure and the '
        'soil’s ability to hold water and nutrients.',
    sha256: '1' * 64,
    source: guideSource,
  ),
  SoilPassage(
    passageId: 12,
    heading: 'Soil > Cassava fertilizer',
    body: 'Cassava responds to potassium; apply MOP on poor soils.',
    sha256: '2' * 64,
    source: guideSource,
  ),
];

final colomboZone = AgroZone(
  code: 'WL3',
  climaticZone: ClimaticZone.wet,
  elevationBand: 'low',
  majorSoil: 'Red Yellow Podzolic soils',
  rainfallMm: 2500,
);

/// A cell with values everywhere: pH 4.89 in the topsoil, like Colombo.
SoilCell colomboCell({AgroZone? zone, bool soil = true}) => SoilCell(
  cellId: 1234,
  zone: zone,
  values: soil
      ? {
          SoilProperty.ph: [480, 495, 500, 510, 520],
          SoilProperty.organicCarbon: [18, 12, 8, 6, 4],
          SoilProperty.clay: [300, 320, 340, 350, 360],
          SoilProperty.sand: [500, 480, 460, 450, 440],
          SoilProperty.silt: [200, 200, 200, 200, 200],
          SoilProperty.cec: [120, 110, 100, 95, 90],
          SoilProperty.fieldCapacity: [300, 300, 300, 290, 280],
          SoilProperty.wiltingPoint: [180, 180, 190, 190, 190],
        }
      : const {},
  source: soilDbSource,
  zoneSource: zoneSource,
);

final colombo = GeoLocation(latitude: 6.9271, longitude: 79.8612);
final atSea = GeoLocation(latitude: 7.5, longitude: 79.0);

PackInfo packInfoOf(String id) => PackInfo(
  packId: id,
  packVersion: '2026.12.1',
  kbVersion: 'kb-1',
  reviewStatus: ReviewStatus.unreviewed,
);

class FakeSoilKnowledge implements SoilKnowledge {
  FakeSoilKnowledge({
    Map<String, List<SoilCrop>>? crops,
    Map<String, List<FertilizerSchedule>>? schedules,
    List<LimeRate>? lime,
    List<SoilPassage>? found,
    this.fail,
  }) : crops =
           crops ??
           {
             'okra': [okra],
             'paddy': [paddy],
             'rice': [paddy],
             'chilli': [chilli],
             'cassava': [cassava],
           },
       scheduleTable =
           schedules ??
           {
             'okra': [okraSchedule],
             'paddy': paddySchedules,
             'chilli': [chilliSchedule],
           },
       lime = lime ?? limeTable(),
       found = found ?? passages;

  final Map<String, List<SoilCrop>> crops;
  final Map<String, List<FertilizerSchedule>> scheduleTable;
  final List<LimeRate> lime;
  final List<SoilPassage> found;
  final PortException? fail;
  final List<String> queries = [];

  Future<T> _answer<T>(T value) async {
    if (fail != null) throw fail!;
    return value;
  }

  @override
  Future<PackInfo> packInfo() => _answer(packInfoOf('soil-knowledge'));

  @override
  Future<List<SoilCrop>> resolveCrop(String name) =>
      _answer(crops[name.trim().toLowerCase()] ?? const []);

  @override
  Future<List<SoilCropName>> cropNames() => _answer([
    for (final entry in crops.entries)
      for (final crop in entry.value) (name: entry.key, cropId: crop.cropId),
  ]);

  @override
  Future<List<FertilizerSchedule>> schedules(String cropId) =>
      _answer(scheduleTable[cropId] ?? const []);

  @override
  Future<List<LimeRate>> limeRates() => _answer(lime);

  @override
  Future<List<SoilPassage>> search(String query, {required int limit}) {
    queries.add(query);
    return _answer(found.take(limit).toList());
  }
}

class FakeSoilMap implements SoilMap {
  FakeSoilMap({this.cell, this.hang = false});

  final SoilCell? cell;

  /// Never answers, to test deadlines and cancellation.
  final bool hang;

  @override
  Future<PackInfo> packInfo() async => packInfoOf('soil-map');

  @override
  Future<SoilCell?> cellAt(GeoLocation location) {
    if (hang) return Completer<SoilCell?>().future;
    // West of the coast is the sea.
    return Future.value(location.longitude < 79.5 ? null : cell);
  }
}

SoilTaskRunner soilRunner({SoilKnowledge? knowledge, SoilMap? map}) =>
    SoilTaskRunner(
      knowledge: knowledge ?? FakeSoilKnowledge(),
      map: map ?? FakeSoilMap(cell: colomboCell(zone: colomboZone)),
      clock: () => testNow,
    );

AgentRegistration soil({SoilKnowledge? knowledge, SoilMap? map}) =>
    soilRegistration(
      knowledge: knowledge ?? FakeSoilKnowledge(),
      map: map ?? FakeSoilMap(cell: colomboCell(zone: colomboZone)),
      clock: () => testNow,
    );

TaskInvocation soilRequest(
  OperationId operation,
  Map<String, TypedValue> inputs, {
  String taskId = 't1',
  DateTime? deadline,
  Future<void>? cancellation,
}) => TaskInvocation(
  correlation: TaskCorrelation(
    turnId: 'turn-1',
    revision: 1,
    taskId: taskId,
    invocationId: 'invocation-1',
    requestId: 'request-1',
    attempt: 1,
    operationId: operation,
    implementationId: '${operation.value}.local.offline',
    site: ExecutionSite.local,
    inputDigest: 'digest-1',
    contractVersion: 1,
    policyVersion: 'policy-1',
  ),
  inputs: inputs,
  reads: [ConsumedInputVersion(key: 'crop', version: 1, digest: 'c-1')],
  deadline: deadline ?? testNow.add(const Duration(seconds: 30)),
  locale: 'en-LK',
  cancellation: cancellation ?? Completer<void>().future,
);

TypedValue crop(String name) => TypedValue(type: cropValueType, value: name);
TypedValue place(GeoLocation at) =>
    TypedValue(type: locationValueType, value: at);
TypedValue area(int tenths, AreaUnit unit) => TypedValue(
  type: areaValueType,
  value: FieldArea(amountTenths: tenths, unit: unit),
);
TypedValue conditions(FertilizerConditions value) =>
    TypedValue(type: fertilizerConditionsValueType, value: value);
TypedValue soilTest(int phTenths, {LimeTexture? texture}) => TypedValue(
  type: soilTestValueType,
  value: SoilTestValues(phTenths: phTenths, texture: texture),
);
TypedValue question(String text) =>
    TypedValue(type: questionValueType, value: text);

TaskInvocation fertilizerRequest({
  String name = 'okra',
  GeoLocation? at,
  TypedValue? size,
  FertilizerConditions? given,
}) => soilRequest(soilFertilizerOperation, {
  'crop': crop(name),
  if (at != null) 'location': place(at),
  'area': ?size,
  if (given != null) 'conditions': conditions(given),
});

TaskInvocation profileRequest({GeoLocation? at, String? name}) => soilRequest(
  soilProfileOperation,
  {'location': place(at ?? colombo), if (name != null) 'crop': crop(name)},
);

TaskInvocation testRequest({
  String name = 'okra',
  int ph = 52,
  LimeTexture? texture,
}) => soilRequest(soilTestOperation, {
  'crop': crop(name),
  'test': soilTest(ph, texture: texture),
});

TaskInvocation guidanceRequest({String text = 'how to improve my soil'}) =>
    soilRequest(soilGuidanceOperation, {'question': question(text)});
