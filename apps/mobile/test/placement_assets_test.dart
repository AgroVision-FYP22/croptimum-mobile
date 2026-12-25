import 'dart:io';

import 'package:croptimum_mobile/app/cost_placement.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:croptimum_mobile/app/link_history_store.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

void main() {
  test('the app assets equal the settings files of the package', () {
    for (final asset in [costPolicyAsset, turnRouterAsset]) {
      final name = asset.split('/').last;
      expect(
        File(asset).readAsBytesSync(),
        File('../../packages/croptimum_orchestration/config/$name')
            .readAsBytesSync(),
        reason: name,
      );
    }
  });

  test('the settings load from the app bundle', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    final placement = await CostPlacement.load(
      bundle: rootBundle,
      store: FileLinkHistoryStore(() async => Directory.systemTemp.path),
    );

    expect(placement.config.version, isNotEmpty);
  });

  group('the link history file', () {
    late Directory dir;
    late FileLinkHistoryStore store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('croptimum_link_');
      store = FileLinkHistoryStore(() async => dir.path);
    });

    tearDown(() => dir.deleteSync(recursive: true));

    test('keeps what was written', () async {
      final history = LinkHistory()
        ..add(mbps: 1.4, drops: 2, seconds: 30, startedOffline: false);

      await store.write(history);

      expect((await store.read()).toJson(), history.toJson());
    });

    test('is empty when missing or damaged', () async {
      expect((await store.read()).at(1.4).questions, 0);
      for (final text in ['not json', '[1, 2]']) {
        File('${dir.path}/link_history.json').writeAsStringSync(text);
        expect((await store.read()).at(1.4).questions, 0);
      }
    });
  });
}
