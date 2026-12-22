import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:test/test.dart';

import '../support/soil_test_packs.dart';
import '../support/test_pack.dart' show throwsPort;

void main() {
  group('SqliteSoilKnowledge', () {
    late SoilTestPack pack;
    late SqliteSoilKnowledge knowledge;

    setUp(() async {
      pack = SoilTestPack.knowledge();
      knowledge = await SqliteSoilKnowledge.open(
        pack.packPath,
        pack.manifestPath,
      );
    });

    tearDown(() {
      knowledge.close();
      pack.delete();
    });

    test('reports the pack identity', () async {
      final info = await knowledge.packInfo();
      expect(info.packId, 'croptimum.soil.knowledge');
      expect(info.reviewStatus, ReviewStatus.unreviewed);
    });

    test('resolves a crop by alias, case and spacing ignored', () async {
      final crops = await knowledge.resolveCrop('  Ladies   FINGERS ');
      expect(crops.single.cropId, 'okra');
      expect(crops.single.phRange?.minTenths, 55);
      expect(crops.single.phRange?.quote, 'best range 5.5–6.8');
      expect(
        crops.single.phRange?.source.snapshotDate,
        DateTime.utc(2026, 8, 27),
      );
    });

    test('resolves a plural, and nothing for an unknown name', () async {
      expect((await knowledge.resolveCrop('tomatoes')).single.cropId, 'okra');
      expect((await knowledge.resolveCrop('okras')).single.cropId, 'okra');
      expect(await knowledge.resolveCrop('coconut'), isEmpty);
      expect(await knowledge.resolveCrop('   '), isEmpty);
    });

    test('lists every crop name with its crop, in name order', () async {
      expect(await knowledge.cropNames(), [
        (name: 'ladies fingers', cropId: 'okra'),
        (name: 'okra', cropId: 'okra'),
        (name: 'paddy', cropId: 'paddy'),
        (name: 'rice', cropId: 'paddy'),
        (name: 'tomato', cropId: 'okra'),
      ]);
    });

    test('a crop without a stated range has none', () async {
      expect((await knowledge.resolveCrop('rice')).single.phRange, isNull);
    });

    test('reads a schedule with its stages, in fertilizer order', () async {
      final schedule = (await knowledge.schedules('okra')).single;
      expect(schedule.unit, ScheduleUnit.kgPerHectare);
      expect(schedule.stages.map((s) => s.label), ['Basal', 'Top dressing']);
      final basal = schedule.stages.first.amounts;
      expect(basal.map((a) => a.fertilizer), [Fertilizer.urea, Fertilizer.tsp]);
      expect(basal.last.amountTenths, 1950);
      expect(basal.last.soilTestAdvised, isTrue);
      final mop = schedule.stages.last.amounts.last;
      expect(mop.fertilizer, Fertilizer.mop);
      expect(mop.amountTenths, isNull);
      expect(mop.cellText, '–');
    });

    test('reads the conditions a schedule applies under', () async {
      final [wet, dry] = await knowledge.schedules('paddy');
      expect(wet.conditions.zones, {ClimaticZone.wet});
      expect(wet.conditions.excludedDistricts, ['Badulla']);
      expect(wet.conditions.varietyAgeTenthsMonths, 35);
      expect(wet.note, 'One zinc cell is blank.');
      expect(wet.source.snapshotDate, isNull);
      expect(dry.conditions.zones, {
        ClimaticZone.intermediate,
        ClimaticZone.dry,
      });
      expect(dry.conditions.districts, ['Ampara', 'Polonnaruwa']);
      expect(dry.conditions.cropping, CroppingSystem.upland);
      expect(dry.conditions.growthHabit, GrowthHabit.pole);
      expect(await knowledge.schedules('coconut'), isEmpty);
    });

    test('reads the lime table', () async {
      final rates = await knowledge.limeRates();
      expect(rates.map((r) => (r.phTenths, r.texture, r.kgPerHectare)), [
        (50, LimeTexture.loam, 6000),
        (50, LimeTexture.sandyLoam, 5550),
        (62, LimeTexture.loam, 850),
      ]);
    });

    test('searches passages on any topical word', () async {
      final hits = await knowledge.search(
        'How do I fix acid soil with lime?',
        limit: 5,
      );
      expect(hits.first.passageId, 2);
      expect(hits.first.source.sourceId, 'kb:paddy');
      expect(await knowledge.search('what is the', limit: 5), isEmpty);
      expect(() => knowledge.search('lime', limit: 0), throwsArgumentError);
    });

    test('query syntax in the question is not read as syntax', () async {
      expect(
        await knowledge.search('compost" OR passage_fts:* NEAR(', limit: 5),
        isNotEmpty,
      );
    });

    test('a closed pack is unavailable', () async {
      knowledge.close();
      expect(knowledge.packInfo(), throwsPort(PortErrorCode.unavailable));
    });
  });

  group('opening a soil knowledge pack', () {
    test('rejects a pack whose hash differs from the manifest', () async {
      final pack = SoilTestPack.knowledge();
      addTearDown(pack.delete);
      File(pack.packPath).writeAsBytesSync([0], mode: FileMode.append);
      expect(
        SqliteSoilKnowledge.open(pack.packPath, pack.manifestPath),
        throwsPort(PortErrorCode.corrupt),
      );
    });

    test('rejects a manifest for another pack', () async {
      final pack = SoilTestPack.knowledge();
      addTearDown(pack.delete);
      pack.writeManifest((m) => m['packId'] = 'croptimum.soil.map');
      expect(
        SqliteSoilKnowledge.open(pack.packPath, pack.manifestPath),
        throwsPort(PortErrorCode.corrupt),
      );
    });

    test('rejects pack_info that disagrees with the manifest', () async {
      final pack = SoilTestPack.knowledge(
        sql: ["UPDATE pack_info SET value = '9' WHERE key = 'packVersion'"],
      );
      addTearDown(pack.delete);
      expect(
        SqliteSoilKnowledge.open(pack.packPath, pack.manifestPath),
        throwsPort(PortErrorCode.corrupt),
      );
    });

    test('rejects a schedule that names a missing source', () async {
      final pack = SoilTestPack.knowledge(
        sql: ["UPDATE schedule SET source_id = 'kb:gone' WHERE ordinal = 1"],
      );
      addTearDown(pack.delete);
      final knowledge = await SqliteSoilKnowledge.open(
        pack.packPath,
        pack.manifestPath,
      );
      addTearDown(knowledge.close);
      expect(knowledge.schedules('okra'), throwsPort(PortErrorCode.corrupt));
    });

    test('a missing file is unavailable', () async {
      expect(
        SqliteSoilKnowledge.open('/no/such/pack.sqlite', '/no/manifest.json'),
        throwsPort(PortErrorCode.unavailable),
      );
    });
  });

  group('SqliteSoilMap', () {
    late SoilTestPack pack;
    late SqliteSoilMap map;

    setUp(() async {
      pack = SoilTestPack.map();
      map = await SqliteSoilMap.open(pack.packPath, pack.manifestPath);
    });

    tearDown(() {
      map.close();
      pack.delete();
    });

    test('finds the cell that holds a location', () async {
      final cell = await map.cellAt(
        GeoLocation(latitude: 7.9, longitude: 80.1),
      );
      expect(cell!.cellId, 0);
      expect(cell.zone?.code, 'WL3');
      expect(cell.zone?.climaticZone, ClimaticZone.wet);
      expect(cell.value(SoilProperty.ph, SoilDepth.cm0to5), 525);
      expect(cell.value(SoilProperty.ph, SoilDepth.cm60to100), 560);
      expect(cell.value(SoilProperty.clay, SoilDepth.cm5to15), isNull);
      expect(cell.source.sourceId, 'lk-national-soil-database');
      expect(cell.hasSoil, isTrue);
    });

    test('a zoned cell without soil values', () async {
      // Row 1, column 1.
      final cell = await map.cellAt(
        GeoLocation(latitude: 7.4, longitude: 80.6),
      );
      expect(cell!.cellId, 4);
      expect(cell.hasSoil, isFalse);
      expect(cell.zone?.code, 'WL3');
    });

    test('nothing outside the grid or where no cell is stored', () async {
      expect(
        await map.cellAt(GeoLocation(latitude: 8.1, longitude: 80.1)),
        isNull,
      );
      expect(
        await map.cellAt(GeoLocation(latitude: 7.9, longitude: 79.9)),
        isNull,
      );
      expect(
        await map.cellAt(GeoLocation(latitude: 7.9, longitude: 81.6)),
        isNull,
      );
      expect(
        await map.cellAt(GeoLocation(latitude: 6.9, longitude: 80.1)),
        isNull,
      );
      expect(
        await map.cellAt(GeoLocation(latitude: 7.9, longitude: 80.6)),
        isNull,
      );
    });

    test('rejects a pack without its grid', () async {
      final broken = SoilTestPack.map(
        sql: ["DELETE FROM pack_info WHERE key = 'gridCols'"],
      );
      addTearDown(broken.delete);
      expect(
        SqliteSoilMap.open(broken.packPath, broken.manifestPath),
        throwsPort(PortErrorCode.corrupt),
      );
    });
  });

  test('buildAnyWordQuery drops stop words and quotes the rest', () {
    expect(
      buildAnyWordQuery('What is the best pH for "rice"?'),
      '"ph" OR "rice"',
    );
    expect(buildAnyWordQuery('how is it'), isNull);
  });
}
