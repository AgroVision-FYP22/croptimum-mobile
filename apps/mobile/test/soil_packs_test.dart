import 'dart:io';

import 'package:croptimum_mobile/app/soil_packs.dart';
import 'package:flutter_test/flutter_test.dart';

/// The packs built by `knowledge_packs/tools`, when present. They are not
/// committed, so the test that reads them is skipped without them.
final builtPacks = Directory('../../knowledge_packs/build');

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('soil_packs'));
  tearDown(() => root.deleteSync(recursive: true));

  void place(String folder, String file, List<int> bytes) {
    final path = '${root.path}/packs/$folder/$file';
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  test('no packs yet: the agent is left out, nothing is wrong', () async {
    final result = await openSoilPacks(root.path);

    expect(result.outcome, SoilPacksOutcome.missing);
    expect(result.packs, isNull);
  });

  test('one pack missing counts as missing', () async {
    place('soil', 'soil_knowledge.sqlite', [1]);
    place('soil', 'manifest.json', [1]);

    expect((await openSoilPacks(root.path)).outcome, SoilPacksOutcome.missing);
  });

  test('a pack that fails its checks is unusable, with a reason', () async {
    for (final (folder, pack) in [
      ('soil', 'soil_knowledge.sqlite'),
      ('soil_map', 'soil_map.sqlite'),
    ]) {
      place(folder, pack, 'not a database'.codeUnits);
      place(folder, 'manifest.json', '{}'.codeUnits);
    }

    final result = await openSoilPacks(root.path);

    expect(result.outcome, SoilPacksOutcome.unusable);
    expect(result.packs, isNull);
    expect(result.reason, contains('PortException'));
  });

  test(
    'the built packs open and answer for Colombo',
    () async {
      for (final (folder, pack) in [
        ('soil', 'soil_knowledge.sqlite'),
        ('soil_map', 'soil_map.sqlite'),
      ]) {
        for (final file in [pack, 'manifest.json']) {
          place(
            folder,
            file,
            File('${builtPacks.path}/$folder/$file').readAsBytesSync(),
          );
        }
      }

      final result = await openSoilPacks(root.path);

      expect(result.outcome, SoilPacksOutcome.opened);
      final crops = await result.packs!.knowledge.resolveCrop('rice');
      expect(crops.single.cropId, 'paddy');
    },
    skip: File('${builtPacks.path}/soil_map/soil_map.sqlite').existsSync()
        ? false
        : 'build the soil packs to run this',
  );
}
