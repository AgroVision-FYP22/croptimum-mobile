import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/android_local_model.dart';
import 'package:croptimum_mobile/app/local_models.dart';
import 'package:croptimum_mobile/app/role_adapters.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

/// The downloader against a local server; no real model is fetched.
void main() {
  late Directory folder;
  late HttpServer server;
  late File model;
  late File adapter;
  final served = <String, List<int>>{};
  final requests = <String>[];

  final base = List.filled(3000, 1);
  final v1 = List.filled(500, 2);
  final v2 = List.filled(500, 3);

  setUp(() async {
    served
      ..clear()
      ..addAll({'/base': base, '/adapter': v1});
    requests.clear();
    folder = await Directory.systemTemp.createTemp('local_model');
    model = File('${folder.path}/base.gguf');
    adapter = roleAdapterFile(model.path, SlmRole.planner);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add(request.uri.path);
      final body = served[request.uri.path];
      if (body == null) {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        request.response.add(body);
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    await folder.delete(recursive: true);
  });

  PinnedFile pin(String path, List<int> content) => PinnedFile(
    name: path,
    url: 'http://127.0.0.1:${server.port}$path',
    sizeBytes: content.length,
    sha256: crypto.sha256.convert(content).toString(),
  );
  AndroidLocalModel local({List<int>? wanted, bool withAdapter = true}) =>
      AndroidLocalModel(
        model.path,
        model: pin('/base', base),
        adapters: {
          if (withAdapter) SlmRole.planner: pin('/adapter', wanted ?? v1),
        },
      );

  test('installs the model and the adapter, and reports the total', () async {
    final files = local();
    expect(files.sizeBytes, 3500);
    expect(await files.isInstalled(), isFalse);
    final progress = <int>[];
    await files.install(progress.add);
    expect(await files.isInstalled(), isTrue);
    expect(await model.readAsBytes(), base);
    expect(await adapter.readAsBytes(), v1);
    expect(progress.last, 3500);
    expect(progress, [...progress]..sort());
  });

  test('keeps the files that are already there', () async {
    await model.writeAsBytes(base);
    await local().install((_) {});
    expect(requests, ['/adapter']);
  });

  test('replaces an adapter of another version with the same size', () async {
    await local().install((_) {});
    served['/adapter'] = v2;
    final next = local(wanted: v2);
    expect(await next.isInstalled(), isFalse);
    await next.install((_) {});
    expect(await adapter.readAsBytes(), v2);
    expect(requests, ['/base', '/adapter', '/adapter']);
  });

  test('refuses a file with the wrong content and leaves nothing', () async {
    served['/adapter'] = v2;
    await expectLater(local().install((_) {}), throwsFormatException);
    expect(await adapter.exists(), isFalse);
    expect(await File('${adapter.path}.part').exists(), isFalse);
    expect(await local().isInstalled(), isFalse);
    // The model that did arrive is kept for the next try.
    served['/adapter'] = v1;
    await local().install((_) {});
    expect(requests.where((path) => path == '/base'), hasLength(1));
  });

  test('refuses a wrong size and a missing file', () async {
    served['/adapter'] = [...v1, 0];
    await expectLater(local().install((_) {}), throwsFormatException);
    served.remove('/adapter');
    await expectLater(local().install((_) {}), throwsFormatException);
    expect(await adapter.exists(), isFalse);
  });

  test('an adapter supplied by hand is neither fetched nor replaced', () async {
    await adapter.writeAsBytes(v2);
    await local(withAdapter: false).install((_) {});
    expect(await adapter.readAsBytes(), v2);
    expect(requests, ['/base']);
  });

  test('installs an adapter for each role beside the model', () async {
    served['/judge'] = v2;
    final files = AndroidLocalModel(
      model.path,
      model: pin('/base', base),
      adapters: {
        SlmRole.planner: pin('/adapter', v1),
        SlmRole.judge: pin('/judge', v2),
      },
    );
    expect(files.sizeBytes, 4000);
    await files.install((_) {});
    expect(await files.isInstalled(), isTrue);
    expect(await roleAdapterFile(model.path, SlmRole.judge).readAsBytes(), v2);
  });

  test('says which file is not published, and accepts it by hand', () async {
    final files = AndroidLocalModel(
      model.path,
      model: pin('/base', base),
      adapters: {
        SlmRole.planner: PinnedFile(
          name: 'planner.gguf',
          sizeBytes: v1.length,
          sha256: crypto.sha256.convert(v1).toString(),
        ),
      },
    );
    await expectLater(
      files.install((_) {}),
      throwsA(
        isA<UnpublishedFile>().having((e) => e.name, 'name', 'planner.gguf'),
      ),
    );
    expect(await files.isInstalled(), isFalse);
    await adapter.writeAsBytes(v1);
    await files.install((_) {});
    expect(await files.isInstalled(), isTrue);
    expect(requests, ['/base']);
  });

  test('the pinned files name one commit and a full hash', () {
    for (final file in [
      baseModel,
      plannerAdapter,
      synthesizerAdapter,
      judgeAdapter,
      answeringSynthesizerAdapter,
      answeringJudgeAdapter,
    ]) {
      expect(file.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      if (file.url == null) continue;
      expect(
        file.url,
        matches(
          RegExp(
            r'^https://huggingface\.co/[\w.-]+/[\w.-]+/resolve/[0-9a-f]{40}/'
            '${RegExp.escape(file.name)}\$',
          ),
        ),
      );
    }
  });

  test('the native side expects the same model file', () async {
    final channel = await File(
      'android/app/src/main/kotlin/org/croptimum/croptimum_mobile/'
      'SlmChannel.kt',
    ).readAsString();
    expect(channel, contains('MODEL_FILE = "${baseModel.name}"'));
    expect(channel, contains('MODEL_BYTES = ${baseModel.sizeBytes}L'));
  });
}
